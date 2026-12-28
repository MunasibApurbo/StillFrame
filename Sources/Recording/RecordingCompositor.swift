import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Single shared CoreGraphics / CoreImage / AVFoundation frame compositor used by BOTH
/// live preview inside `RecordingEditorWindow` and final MP4 / MOV / GIF export.
enum RecordingCompositor {
    private static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    private nonisolated(unsafe) static let wallpaperCache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 4
        return c
    }()

    private static func suiteWallpaper(isDark: Bool) -> CGImage? {
        let key = (isDark ? "PreviewWallpaperDark" : "PreviewWallpaperLight") as NSString
        if let hit = wallpaperCache.object(forKey: key) { return hit }
        guard let url = Bundle.main.url(forResource: key as String, withExtension: "jpg")
                ?? Bundle.main.url(forResource: key as String, withExtension: "jpg", subdirectory: "Stillframe_Stillframe.bundle"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        wallpaperCache.setObject(img, forKey: key)
        return img
    }

    static func outputSize(for project: RecordingProject, resolution: RecordingResolutionPreset = .source) -> CGSize {
        let baseW = CGFloat(max(2, project.width))
        let baseH = CGFloat(max(2, project.height))
        let scaleRef = max(baseW, baseH) / 1920.0
        let pad = CGFloat(max(0, project.frame.padding)) * scaleRef
        var w = baseW + pad * 2
        var h = baseH + pad * 2
        if let targetRatio = project.frame.aspect.ratio, targetRatio > 0 {
            let current = w / max(1, h)
            if current < targetRatio {
                w = h * targetRatio
            } else if current > targetRatio {
                h = w / targetRatio
            }
        }
        if let maxLong = resolution.maxLongEdge {
            let longEdge = max(w, h)
            if longEdge > maxLong {
                let s = maxLong / longEdge
                w *= s
                h *= s
            }
        }
        // Keep even dimensions for hardware H.264 / HEVC encoders.
        let ew = max(2, Int((w / 2).rounded()) * 2)
        let eh = max(2, Int((h / 2).rounded()) * 2)
        return CGSize(width: ew, height: eh)
    }

    static func renderFrame(
        project: RecordingProject,
        screenFrame: CGImage,
        webcamFrame: CGImage?,
        at time: Double,
        outputSize: CGSize,
        smoothedSamples: [CursorSample],
        isDark: Bool = true
    ) -> CGImage? {
        let width = max(2, Int(outputSize.width.rounded()))
        let height = max(2, Int(outputSize.height.rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.interpolationQuality = .high

        // 1. Background (Suite wallpaper / gradient / solid + optional Gaussian blur)
        drawBackground(style: project.frame, in: ctx, rect: canvas, isDark: isDark)

        // 2. Compute screen card rect inside padded canvas
        let scaleRef = CGFloat(max(width, height)) / 1920.0
        let pad = CGFloat(max(0, project.frame.padding)) * scaleRef
        let innerBounds = canvas.insetBy(dx: pad, dy: pad)
        let srcAspect = CGFloat(max(1, screenFrame.width)) / CGFloat(max(1, screenFrame.height))
        let dstRect = aspectFit(aspect: srcAspect, inside: innerBounds)
        let cornerR = min(CGFloat(max(0, project.frame.cornerRadius)) * scaleRef, min(dstRect.width, dstRect.height) * 0.25)

        // 3. Drop shadow under screen card
        let cardPath = CGPath(roundedRect: dstRect, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)
        if project.frame.shadow > 0.01 {
            ctx.saveGState()
            let shadowAlpha = min(0.75, project.frame.shadow * 0.65)
            ctx.setShadow(
                offset: CGSize(width: 0, height: -14 * scaleRef),
                blur: 38 * scaleRef,
                color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: shadowAlpha)
            )
            ctx.addPath(cardPath)
            ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.09, blue: 0.08, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 4. Camera zoom/pan evaluation (clamped inside screen bounds)
        let cam = CursorMath.cameraTransform(at: time, segments: project.zoomSegments)
        let zoom = CGFloat(cam.scale)
        let focus = CGPoint(x: cam.focusX, y: 1.0 - cam.focusY) // convert top-left to CG bottom-left

        // Draw zoomed screen + cursor + click ripples clipped to rounded card
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()

        let zoomedW = dstRect.width * zoom
        let zoomedH = dstRect.height * zoom
        var drawX = dstRect.midX - focus.x * zoomedW
        var drawY = dstRect.midY - focus.y * zoomedH
        drawX = min(dstRect.minX, max(dstRect.maxX - zoomedW, drawX))
        drawY = min(dstRect.minY, max(dstRect.maxY - zoomedH, drawY))
        let screenDrawRect = CGRect(x: drawX, y: drawY, width: zoomedW, height: zoomedH)

        ctx.draw(screenFrame, in: screenDrawRect)

        // 5. Click highlights & smooth vector cursor
        if project.cursor.enabled {
            let clickColor = NSColor(hexString: project.cursor.clickColorHex)?.usingColorSpace(.sRGB)?.cgColor
                ?? CGColor(srgbRed: 239/255, green: 242/255, blue: 139/255, alpha: 1)

            if project.cursor.clickEffect != .none {
                for (sample, age) in CursorMath.recentClicks(in: smoothedSamples, at: time, window: 0.55) {
                    let pt = CGPoint(
                        x: screenDrawRect.minX + CGFloat(sample.x) * screenDrawRect.width,
                        y: screenDrawRect.maxY - CGFloat(sample.y) * screenDrawRect.height
                    )
                    drawClickEffect(style: project.cursor.clickEffect, at: pt, age: age, color: clickColor, scale: scaleRef, in: ctx)
                }
            }

            let showPointer = !project.cursor.hideWhenIdle || !Self.isCursorIdle(in: smoothedSamples, at: time)
            if showPointer, let pos = CursorMath.samplePosition(
                in: smoothedSamples,
                at: time,
                loopStart: project.effectiveTrimStart,
                loopEnd: project.effectiveTrimEnd,
                loopCursor: project.cursor.loopCursor
            ) {
                let cursorPt = CGPoint(
                    x: screenDrawRect.minX + pos.x * screenDrawRect.width,
                    y: screenDrawRect.maxY - pos.y * screenDrawRect.height
                )
                let sizeFactor = project.cursor.keepSizeConstant
                    ? CGFloat(project.cursor.scale) * scaleRef
                    : CGFloat(project.cursor.scale) * scaleRef * zoom
                let clickBounce: CGFloat = CursorMath.recentClicks(in: smoothedSamples, at: time, window: 0.22)
                    .first.map { CGFloat(1.0 - 0.16 * sin($0.age * .pi)) } ?? 1.0
                drawArrowCursor(at: cursorPt, scale: max(0.35, sizeFactor * clickBounce), in: ctx)
            }
        }
        ctx.restoreGState()

        // Hairline rim on screen card
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.setLineWidth(max(0.75, 1.0 * scaleRef))
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: isDark ? 0.14 : 0.35))
        ctx.strokePath()
        ctx.restoreGState()

        // 6. Optional Webcam Bubble overlay
        if project.webcam.enabled, let webcamFrame {
            drawWebcamBubble(webcamFrame, config: project.webcam, in: canvas, scaleRef: scaleRef, ctx: ctx)
        }

        return ctx.makeImage()
    }

    static func isCursorIdle(in samples: [CursorSample], at time: Double, threshold: Double = 2.0) -> Bool {
        guard let current = CursorMath.samplePosition(in: samples, at: time) else { return false }
        let start = time - threshold
        if start < (samples.first?.t ?? 0) { return false }
        for s in CursorMath.samples(in: samples, from: start, through: time) {
            if s.clicked { return false }
            if hypot(s.x - current.x, s.y - current.y) > 0.004 { return false }
        }
        return true
    }

    private static func drawBackground(style: RecordingFrameStyle, in ctx: CGContext, rect: CGRect, isDark: Bool) {
        let baseImage: CGImage?
        switch style.backgroundKind {
        case .solid:
            let color = NSColor(hexString: style.solidHex)?.usingColorSpace(.sRGB)?.cgColor
                ?? CGColor(srgbRed: 32/255, green: 39/255, blue: 30/255, alpha: 1)
            ctx.setFillColor(color)
            ctx.fill(rect)
            baseImage = nil
        case .gradient:
            if let gradient = CGGradient(colorsSpace: srgbSpace, colors: style.preset.colors as CFArray, locations: nil) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: rect.minX, y: rect.maxY),
                    end: CGPoint(x: rect.maxX, y: rect.minY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }
            baseImage = nil
        case .suite:
            if let img = suiteWallpaper(isDark: isDark) {
                baseImage = img
            } else {
                let c1 = CGColor(srgbRed: 32/255, green: 39/255, blue: 30/255, alpha: 1)
                let c2 = CGColor(srgbRed: 57/255, green: 77/255, blue: 51/255, alpha: 1)
                if let g = CGGradient(colorsSpace: srgbSpace, colors: [c1, c2] as CFArray, locations: nil) {
                    ctx.drawLinearGradient(g, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
                }
                baseImage = nil
            }
        }

        if let baseImage {
            var imgToDraw = baseImage
            if style.blur > 0.5 {
                let ci = CIImage(cgImage: baseImage)
                let blurred = ci.clampedToExtent()
                    .applyingGaussianBlur(sigma: style.blur * 1.4)
                    .cropped(to: ci.extent)
                if let out = ciContext.createCGImage(blurred, from: ci.extent, format: .RGBA8, colorSpace: srgbSpace) {
                    imgToDraw = out
                }
            }
            let srcAspect = CGFloat(imgToDraw.width) / CGFloat(max(1, imgToDraw.height))
            let dstAspect = rect.width / max(1, rect.height)
            let drawRect: CGRect
            if srcAspect > dstAspect {
                let w = rect.height * srcAspect
                drawRect = CGRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: rect.height)
            } else {
                let h = rect.width / srcAspect
                drawRect = CGRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h)
            }
            ctx.draw(imgToDraw, in: drawRect)
        }
    }

    private static func drawClickEffect(style: ClickEffectStyle, at pt: CGPoint, age: Double, color: CGColor, scale: CGFloat, in ctx: CGContext) {
        let a = CGFloat(max(0, 1.0 - age))
        ctx.saveGState()
        switch style {
        case .none:
            break
        case .ripple:
            let r = (10 + CGFloat(age) * 44) * scale
            ctx.setFillColor(color.copy(alpha: a * 0.28)!)
            ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
            ctx.setStrokeColor(color.copy(alpha: a * 0.85)!)
            ctx.setLineWidth(max(1.2, 2.4 * scale))
            ctx.strokeEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
        case .rings:
            for ring in 0..<2 {
                let p = max(0, min(1, age - Double(ring) * 0.16))
                let ra = CGFloat(max(0, 1.0 - p))
                let r = (8 + CGFloat(p) * 48) * scale
                ctx.setStrokeColor(color.copy(alpha: ra * 0.9)!)
                ctx.setLineWidth(max(1.0, 2.0 * scale))
                ctx.strokeEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
            }
        case .spotlight:
            let r = 46 * scale
            if let grad = CGGradient(
                colorsSpace: srgbSpace,
                colors: [color.copy(alpha: a * 0.55)!, color.copy(alpha: 0)!] as CFArray,
                locations: [0, 1]
            ) {
                ctx.drawRadialGradient(grad, startCenter: pt, startRadius: 0, endCenter: pt, endRadius: r, options: [])
            }
        }
        ctx.restoreGState()
    }

    private static func drawArrowCursor(at pt: CGPoint, scale: CGFloat, in ctx: CGContext) {
        let s = 22.0 * scale
        ctx.saveGState()
        ctx.translateBy(x: pt.x, y: pt.y)
        let path = CGMutablePath()
        // Crisp macOS-style pointer arrow (tip at origin, pointing up-left in CG coords).
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: -s * 1.0))
        path.addLine(to: CGPoint(x: s * 0.28, y: -s * 0.78))
        path.addLine(to: CGPoint(x: s * 0.45, y: -s * 1.12))
        path.addLine(to: CGPoint(x: s * 0.60, y: -s * 1.04))
        path.addLine(to: CGPoint(x: s * 0.44, y: -s * 0.70))
        path.addLine(to: CGPoint(x: s * 0.75, y: -s * 0.70))
        path.closeSubpath()

        ctx.setShadow(offset: CGSize(width: 0, height: -2 * scale), blur: 5 * scale, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(path)
        ctx.setLineWidth(max(1.0, 1.5 * scale))
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawWebcamBubble(_ frame: CGImage, config: WebcamOverlayConfig, in canvas: CGRect, scaleRef: CGFloat, ctx: CGContext) {
        let short = min(canvas.width, canvas.height)
        let size = max(48, short * CGFloat(config.size))
        let margin = CGFloat(config.margin) * scaleRef
        let rect: CGRect
        switch config.corner {
        case .bottomRight: rect = CGRect(x: canvas.maxX - size - margin, y: canvas.minY + margin, width: size, height: size)
        case .bottomLeft:  rect = CGRect(x: canvas.minX + margin, y: canvas.minY + margin, width: size, height: size)
        case .topRight:    rect = CGRect(x: canvas.maxX - size - margin, y: canvas.maxY - size - margin, width: size, height: size)
        case .topLeft:     rect = CGRect(x: canvas.minX + margin, y: canvas.maxY - size - margin, width: size, height: size)
        }
        let path = WebcamShape.path(for: config.shape, in: rect)

        if config.shadow > 0.01 {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -8 * scaleRef), blur: 24 * scaleRef,
                          color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: min(0.7, config.shadow * 0.7)))
            ctx.addPath(path)
            ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if config.mirror {
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.scaleBy(x: -1, y: 1)
            ctx.translateBy(x: -rect.midX, y: -rect.midY)
        }
        let aspect = CGFloat(frame.width) / CGFloat(max(1, frame.height))
        let drawRect = aspectFill(aspect: aspect, inside: rect)
        ctx.draw(frame, in: drawRect)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.45))
        ctx.setLineWidth(max(1.2, 2.0 * scaleRef))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func aspectFit(aspect: CGFloat, inside bounds: CGRect) -> CGRect {
        let bw = max(1, bounds.width), bh = max(1, bounds.height)
        if aspect > bw / bh {
            let h = bw / aspect
            return CGRect(x: bounds.minX, y: bounds.midY - h / 2, width: bw, height: h)
        }
        let w = bh * aspect
        return CGRect(x: bounds.midX - w / 2, y: bounds.minY, width: w, height: bh)
    }

    private static func aspectFill(aspect: CGFloat, inside bounds: CGRect) -> CGRect {
        let bw = max(1, bounds.width), bh = max(1, bounds.height)
        if aspect > bw / bh {
            let w = bh * aspect
            return CGRect(x: bounds.midX - w / 2, y: bounds.minY, width: w, height: bh)
        }
        let h = bw / aspect
        return CGRect(x: bounds.minX, y: bounds.midY - h / 2, width: bw, height: h)
    }

    // MARK: - Video & GIF Hardware Export

    static func export(
        project: RecordingProject,
        to destination: URL,
        format: RecordingExportFormat,
        resolution: RecordingResolutionPreset,
        fps: Int,
        isDark: Bool,
        progress: @escaping @Sendable (Double) -> Void,
        isCancelled: @escaping @Sendable () -> Bool
    ) async throws {
        let inputs = [project.screenURL, project.webcamURL, project.micURL].compactMap { $0 }
        guard !inputs.contains(where: { $0.resolvingSymlinksInPath() == destination.resolvingSymlinksInPath() }) else {
            throw NSError(domain: "Stillframe", code: 6, userInfo: [NSLocalizedDescriptionKey: "Choose a different name to preserve the source recording."])
        }
        // A sibling file keeps replacement on the same volume. Until commit,
        // cancellation and write errors leave the previous export untouched.
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".stillframe-\(UUID().uuidString).\(format.ext)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try await encode(project: project, to: temporary, format: format, resolution: resolution,
                         fps: fps, isDark: isDark, progress: progress, isCancelled: isCancelled)
        if Task.isCancelled || isCancelled() { throw CancellationError() }
        if FileManager.default.fileExists(atPath: destination.path) {
            guard try destination.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
    }

    private static func encode(
        project: RecordingProject,
        to destination: URL,
        format: RecordingExportFormat,
        resolution: RecordingResolutionPreset,
        fps: Int,
        isDark: Bool,
        progress: @escaping @Sendable (Double) -> Void,
        isCancelled: @escaping @Sendable () -> Bool
    ) async throws {
        guard let screenURL = project.screenURL, FileManager.default.fileExists(atPath: screenURL.path) else {
            throw NSError(domain: "Stillframe", code: 1, userInfo: [NSLocalizedDescriptionKey: "Source recording not found."])
        }

        let targetSize = outputSize(for: project, resolution: resolution)
        let smoothed = CursorMath.smoothedSamples(project.cursorSamples, amount: project.cursor.smoothing)
        let screenAsset = AVURLAsset(url: screenURL)
        let screenGen = AVAssetImageGenerator(asset: screenAsset)
        screenGen.appliesPreferredTrackTransform = true
        screenGen.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        screenGen.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        let webcamGen: AVAssetImageGenerator? = project.webcamURL.map { url in
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            g.appliesPreferredTrackTransform = true
            g.requestedTimeToleranceBefore = CMTime(seconds: 0.08, preferredTimescale: 600)
            g.requestedTimeToleranceAfter = CMTime(seconds: 0.08, preferredTimescale: 600)
            return g
        }

        // Build output frame timestamp map honoring trim & speed segments.
        let safeFPS = max(format == .gif ? 6 : 15, min(fps, format == .gif ? 24 : 60))
        let outStep = 1.0 / Double(safeFPS)
        var sourceTimes: [Double] = []
        var srcT = project.effectiveTrimStart
        let trimEnd = project.effectiveTrimEnd
        while srcT < trimEnd {
            sourceTimes.append(srcT)
            let rate = CursorMath.activeSpeedRate(at: srcT, segments: project.speedSegments)
            srcT += outStep * rate
        }
        if sourceTimes.isEmpty { sourceTimes.append(project.effectiveTrimStart) }

        if format == .gif {
            guard let dest = CGImageDestinationCreateWithURL(
                destination as CFURL,
                UTType.gif.identifier as CFString,
                sourceTimes.count,
                nil
            ) else {
                throw NSError(domain: "Stillframe", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not create GIF destination."])
            }
            let fileProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
            ]
            CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
            let frameProps: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: outStep]
            ]
            for (idx, t) in sourceTimes.enumerated() {
                if Task.isCancelled || isCancelled() { throw CancellationError() }
                let cmTime = CMTime(seconds: t, preferredTimescale: 600)
                guard let screenCG = await generateFrame(screenGen, at: cmTime) else { continue }
                let camCG = await generateFrame(webcamGen, at: cmTime)
                if let composed = renderFrame(
                    project: project,
                    screenFrame: screenCG,
                    webcamFrame: camCG,
                    at: t,
                    outputSize: targetSize,
                    smoothedSamples: smoothed,
                    isDark: isDark
                ) {
                    CGImageDestinationAddImage(dest, composed, frameProps as CFDictionary)
                }
                progress(Double(idx + 1) / Double(sourceTimes.count))
            }
            guard CGImageDestinationFinalize(dest) else {
                throw NSError(domain: "Stillframe", code: 3, userInfo: [NSLocalizedDescriptionKey: "GIF export failed."])
            }
            return
        }

        // MP4 / MOV via hardware AVAssetWriter
        let writer = try AVAssetWriter(outputURL: destination, fileType: format.fileType)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(targetSize.width),
            AVVideoHeightKey: Int(targetSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(targetSize.width * targetSize.height * CGFloat(safeFPS) * 0.14),
                AVVideoExpectedSourceFrameRateKey: safeFPS
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(targetSize.width),
                kCVPixelBufferHeightKey as String: Int(targetSize.height)
            ]
        )
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "Stillframe", code: 4, userInfo: [NSLocalizedDescriptionKey: "Export could not start."])
        }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)

        for (idx, t) in sourceTimes.enumerated() {
            if Task.isCancelled || isCancelled() { throw CancellationError() }
            while !input.isReadyForMoreMediaData {
                if Task.isCancelled || isCancelled() { throw CancellationError() }
                guard writer.status == .writing else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            let cmTime = CMTime(seconds: t, preferredTimescale: 600)
            guard let screenCG = await generateFrame(screenGen, at: cmTime) else { continue }
            let camCG = await generateFrame(webcamGen, at: cmTime)
            guard let composed = renderFrame(
                project: project,
                screenFrame: screenCG,
                webcamFrame: camCG,
                at: t,
                outputSize: targetSize,
                smoothedSamples: smoothed,
                isDark: isDark
            ), let pb = makePixelBuffer(from: composed, size: targetSize, pool: adaptor.pixelBufferPool) else { throw CocoaError(.fileWriteUnknown) }

            let pts = CMTime(seconds: Double(idx) * outStep, preferredTimescale: 600)
            guard adaptor.append(pb, withPresentationTime: pts) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
            progress(Double(idx + 1) / Double(sourceTimes.count))
        }

        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "Stillframe", code: 5, userInfo: [NSLocalizedDescriptionKey: "Export failed."])
        }

        // Mux audio if present, not muted, and speed is uniform (avoid desyncing audio on speed-ramped videos).
        if !project.audio.muted && project.speedSegments.isEmpty {
            try await muxAudioIfPresent(project: project, videoURL: destination, format: format)
        }
    }

    private static func makePixelBuffer(from image: CGImage, size: CGSize, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        } else {
            status = CVPixelBufferCreate(
                nil, Int(size.width), Int(size.height), kCVPixelFormatType_32ARGB,
                [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary,
                &pixelBuffer
            )
        }
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(pb),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
        return pb
    }

    private static func generateFrame(_ generator: AVAssetImageGenerator?, at time: CMTime) async -> CGImage? {
        guard let generator else { return nil }
        return try? await generator.image(at: time).image
    }

    private static func muxAudioIfPresent(project: RecordingProject, videoURL: URL, format: RecordingExportFormat) async throws {
        guard let screenURL = project.screenURL else { return }
        let videoAsset = AVURLAsset(url: videoURL)
        let screenAsset = AVURLAsset(url: screenURL)
        let screenAudioTracks = try await screenAsset.loadTracks(withMediaType: .audio)
        let hasSystemAudio = !screenAudioTracks.isEmpty && project.audio.systemVolume > 0.01
        let micAsset = project.micURL.map { AVURLAsset(url: $0) }
        let micAudioTracks: [AVAssetTrack]
        if let micAsset, project.audio.micVolume > 0.01 {
            micAudioTracks = try await micAsset.loadTracks(withMediaType: .audio)
        } else {
            micAudioTracks = []
        }
        let hasMicAudio = !micAudioTracks.isEmpty && project.audio.micVolume > 0.01
        guard hasSystemAudio || hasMicAudio else { return }

        let comp = AVMutableComposition()
        guard let vSrc = try await videoAsset.loadTracks(withMediaType: .video).first,
              let vDst = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CocoaError(.fileReadCorruptFile) }
        let videoDur = try await videoAsset.load(.duration)
        try vDst.insertTimeRange(CMTimeRange(start: .zero, duration: videoDur), of: vSrc, at: .zero)

        let trimRange = CMTimeRange(
            start: CMTime(seconds: project.effectiveTrimStart, preferredTimescale: 600),
            duration: CMTime(seconds: min(CMTimeGetSeconds(videoDur), project.effectiveTrimEnd - project.effectiveTrimStart), preferredTimescale: 600)
        )
        var params: [AVMutableAudioMixInputParameters] = []

        if hasSystemAudio, let aSrc = screenAudioTracks.first,
           let aDst = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try aDst.insertTimeRange(trimRange, of: aSrc, at: .zero)
            let p = AVMutableAudioMixInputParameters(track: aDst)
            p.setVolume(Float(project.audio.systemVolume), at: .zero)
            params.append(p)
        }
        if hasMicAudio, let mSrc = micAudioTracks.first, let micAsset,
           let mDst = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let micDur = (try? await micAsset.load(.duration)) ?? .zero
            let dur = CMTimeMinimum(trimRange.duration, CMTimeSubtract(micDur, trimRange.start))
            if dur > .zero {
                try mDst.insertTimeRange(CMTimeRange(start: trimRange.start, duration: dur), of: mSrc, at: .zero)
                let p = AVMutableAudioMixInputParameters(track: mDst)
                p.setVolume(Float(project.audio.micVolume), at: .zero)
                params.append(p)
            }
        }

        let tmp = videoURL.deletingLastPathComponent().appendingPathComponent(".mux-\(UUID().uuidString).\(format.ext)")
        guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw CocoaError(.fileWriteUnknown) }
        if !params.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = params
            exporter.audioMix = mix
        }
        defer { try? FileManager.default.removeItem(at: tmp) }
        try await exporter.export(to: tmp, as: format.fileType)
        _ = try FileManager.default.replaceItemAt(videoURL, withItemAt: tmp)
    }
}
