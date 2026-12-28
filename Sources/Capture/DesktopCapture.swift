import AppKit
@preconcurrency import ScreenCaptureKit

struct DisplayFrame {
    let screen: NSScreen
    let image: CGImage
    let scale: CGFloat
    let targets: [WindowTarget]
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    static var underPointer: NSScreen? {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main
    }
}

enum CaptureFailure: LocalizedError {
    case noDisplay, clipboard, upload(String), browser
    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No display available."
        case .clipboard: return "Clipboard unavailable."
        case .upload(let reason): return reason
        case .browser: return "Could not open browser."
        }
    }
}

/// Captures displays and windows via ScreenCaptureKit.
enum DesktopCapture {
    private static func captureImage(
        filter: SCContentFilter,
        size: CGSize?,
        scale: CGFloat,
        sourceRect: CGRect? = nil,
        includeCursor: Bool,
        ignoreShadows: Bool = false
    ) async throws -> CGImage {
        let cfg = SCScreenshotConfiguration()
        cfg.showsCursor = includeCursor
        cfg.ignoreShadows = ignoreShadows
        cfg.displayIntent = .local
        cfg.dynamicRange = .sdr
        if let sourceRect {
            cfg.sourceRect = sourceRect
        }
        if let size {
            cfg.width = max(1, Int((size.width * scale).rounded()))
            cfg.height = max(1, Int((size.height * scale).rounded()))
        }
        if let output = try? await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: cfg),
           let image = output.sdrImage {
            return image
        }
        let fallback = SCStreamConfiguration()
        fallback.pixelFormat = kCVPixelFormatType_32BGRA
        fallback.showsCursor = includeCursor
        fallback.ignoreShadowsSingleWindow = ignoreShadows
        fallback.captureResolution = .best
        if let sourceRect {
            fallback.sourceRect = sourceRect
        }
        if let size {
            fallback.width = max(1, Int((size.width * scale).rounded()))
            fallback.height = max(1, Int((size.height * scale).rounded()))
        }
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: fallback)
    }

    static func snapshot(_ filter: SCContentFilter, size: CGSize, scale: CGFloat,
                         window: Bool, includeCursor: Bool = false, windowShadow: Bool = false) async throws -> CGImage {
        let includeShadow = window && windowShadow
        return try await captureImage(
            filter: filter,
            size: includeShadow ? nil : size,
            scale: scale,
            includeCursor: includeCursor,
            ignoreShadows: window && !windowShadow
        )
    }

    @MainActor static func windowCapture(_ window: SCWindow, includeCursor: Bool = false, windowShadow: Bool = false) async throws -> (CGImage, CGFloat) {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let image = try await snapshot(filter, size: filter.contentRect.size, scale: scale,
                                       window: true, includeCursor: includeCursor, windowShadow: windowShadow)
        return (image, scale)
    }

    @MainActor static func window(_ window: SCWindow, includeCursor: Bool = false, windowShadow: Bool = false) async throws -> CGImage {
        let (image, _) = try await windowCapture(window, includeCursor: includeCursor, windowShadow: windowShadow)
        return image
    }

    static func excludedWindows(from windows: [SCWindow], processID: pid_t,
                                excludedWindowIDs: Set<CGWindowID>,
                                excludeOwnPopups: Bool,
                                hideDesktopIcons: Bool = false,
                                cleanWallpaper: Bool = false) -> [SCWindow] {
        let popupLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return windows.filter { window in
            if excludedWindowIDs.contains(window.windowID) { return true }
            if excludeOwnPopups, window.owningApplication?.processID == processID, window.windowLayer >= popupLayer {
                return true
            }
            if (hideDesktopIcons || cleanWallpaper),
               window.owningApplication?.bundleIdentifier == "com.apple.finder",
               window.windowLayer < 0 {
                return true
            }
            if cleanWallpaper, window.windowLayer < 0,
               window.owningApplication?.bundleIdentifier == "com.apple.WindowManager"
               || ((window.owningApplication?.bundleIdentifier ?? "").isEmpty
                   && ((window.title ?? "").contains("Backstop") || (window.title ?? "") == "underbelly")) {
                return true
            }
            return false
        }
    }

    static func eligibleWindows(from windows: [SCWindow], excluding excludedIDs: Set<CGWindowID>) -> [SCWindow] {
        windows.filter { !excludedIDs.contains($0.windowID) && $0.windowLayer == 0 && !$0.frame.isEmpty }
    }

    struct DisplayCaptureTarget: @unchecked Sendable {
        let display: SCDisplay
        let filter: SCContentFilter
        let scale: CGFloat
    }

    @MainActor static func makeDisplayFilter(for rect: CGRect,
                                             displayID: CGDirectDisplayID? = nil,
                                             excludedWindowIDs: Set<CGWindowID> = [],
                                             hideDesktopIcons: Bool = false,
                                             cleanWallpaper: Bool = false) async throws -> DisplayCaptureTarget {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let pid = ProcessInfo.processInfo.processIdentifier
        let excluded = excludedWindows(
            from: content.windows,
            processID: pid,
            excludedWindowIDs: excludedWindowIDs,
            excludeOwnPopups: false,
            hideDesktopIcons: hideDesktopIcons,
            cleanWallpaper: cleanWallpaper
        )
        let targetDisplay = displayID.flatMap { id in content.displays.first { $0.displayID == id } }
            ?? content.displays.first { $0.frame.intersects(rect) }
            ?? content.displays.first
        guard let display = targetDisplay else { throw CaptureFailure.noDisplay }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        return DisplayCaptureTarget(display: display, filter: filter, scale: CGFloat(filter.pointPixelScale))
    }

    @MainActor static func captureRegion(in rect: CGRect,
                                         using target: DisplayCaptureTarget,
                                         includeCursor: Bool = false,
                                         cleanWallpaper: Bool = false) async throws -> (CGImage, CGFloat) {
        let display = target.display
        let localRect = CGRect(
            x: rect.minX - display.frame.minX,
            y: rect.minY - display.frame.minY,
            width: rect.width,
            height: rect.height
        ).intersection(CGRect(origin: .zero, size: display.frame.size))
        guard !localRect.isNull, localRect.width >= 1, localRect.height >= 1 else { throw CaptureFailure.noDisplay }

        let image = try await captureImage(
            filter: target.filter,
            size: localRect.size,
            scale: target.scale,
            sourceRect: localRect,
            includeCursor: includeCursor
        )
        return (cleanWallpaper ? compositeCleanWallpaper(over: image) : image, target.scale)
    }

    @MainActor static func regionSnapshot(in rect: CGRect,
                                          displayID: CGDirectDisplayID? = nil,
                                          includeCursor: Bool = false,
                                          excludedWindowIDs: Set<CGWindowID> = [],
                                          hideDesktopIcons: Bool = false,
                                          cleanWallpaper: Bool = false) async throws -> (CGImage, CGFloat) {
        let target = try await makeDisplayFilter(
            for: rect,
            displayID: displayID,
            excludedWindowIDs: excludedWindowIDs,
            hideDesktopIcons: hideDesktopIcons,
            cleanWallpaper: cleanWallpaper
        )
        return try await captureRegion(in: rect, using: target, includeCursor: includeCursor, cleanWallpaper: cleanWallpaper)
    }

    private static func compositeCleanWallpaper(over image: CGImage) -> CGImage {
        guard let sample = ImageFile.cachedSampleImage(maxSize: 1600),
              let ctx = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: ImageFile.rgbColorSpace(for: image),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return image }
        let target = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let scale = max(target.width / CGFloat(sample.width), target.height / CGFloat(sample.height))
        let drawW = CGFloat(sample.width) * scale
        let drawH = CGFloat(sample.height) * scale
        ctx.setBlendMode(.copy)
        ctx.draw(sample, in: CGRect(x: (target.width - drawW) / 2, y: (target.height - drawH) / 2, width: drawW, height: drawH))
        ctx.setBlendMode(.normal)
        ctx.draw(image, in: target)
        return ctx.makeImage() ?? image
    }

    @MainActor static func frames(mode: CaptureMode, pointerID: CGDirectDisplayID?,
                                  includeCursor: Bool = false, collectTargets: Bool = false,
                                  excludedWindowIDs: Set<CGWindowID> = [],
                                  excludeOwnPopups: Bool = false,
                                  hideDesktopIcons: Bool = false,
                                  cleanWallpaper: Bool = false) async throws -> ([DisplayFrame], [CGWindowID: SCWindow]) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let pid = ProcessInfo.processInfo.processIdentifier
        let excludedWindows = excludedWindows(
            from: content.windows, processID: pid,
            excludedWindowIDs: excludedWindowIDs, excludeOwnPopups: excludeOwnPopups,
            hideDesktopIcons: hideDesktopIcons, cleanWallpaper: cleanWallpaper
        )
        let excludedIDs = Set(excludedWindows.map(\.windowID))
        let needsWindows = mode == .window || collectTargets
        let eligible = needsWindows ? eligibleWindows(from: content.windows, excluding: excludedIDs) : []
        let byID = Dictionary(uniqueKeysWithValues: eligible.map { ($0.windowID, $0) })
        let info = needsWindows ? CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] : nil
        let ordered = info?.compactMap { row in (row[kCGWindowNumber as String] as? NSNumber).flatMap { byID[$0.uint32Value] } } ?? eligible

        struct PendingDisplay {
            let screen: NSScreen
            let frameRect: CGRect
            let scale: CGFloat
            let filter: SCContentFilter
            let rawTargets: [WindowTarget]
        }

        let displaysByID = Dictionary(content.displays.map { ($0.displayID, $0) }, uniquingKeysWith: { first, _ in first })
        var pending: [PendingDisplay] = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID, let display = displaysByID[id] else { continue }
            if mode == .display, let pointerID, display.displayID != pointerID { continue }
            let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)
            let frameRect = display.frame
            let rawTargets: [WindowTarget] = !needsWindows ? [] : ordered.compactMap { window in
                let clipped = window.frame.intersection(frameRect)
                guard !clipped.isNull, clipped.width > 2, clipped.height > 2 else { return nil }
                let box = CGRect(x: clipped.minX - frameRect.minX, y: clipped.minY - frameRect.minY,
                                 width: clipped.width, height: clipped.height)
                let name = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? window.owningApplication?.applicationName ?? "Window"
                return WindowTarget(id: window.windowID, title: name, rect: box)
            }
            pending.append(PendingDisplay(
                screen: screen,
                frameRect: frameRect,
                scale: CGFloat(filter.pointPixelScale),
                filter: filter,
                rawTargets: rawTargets
            ))
        }

        guard !pending.isEmpty else { throw CaptureFailure.noDisplay }

        let captured: [Int: CGImage]
        if pending.count == 1, let single = pending.first {
            let raw = try await snapshot(single.filter, size: single.frameRect.size, scale: single.scale,
                                         window: false, includeCursor: includeCursor)
            captured = [0: cleanWallpaper ? compositeCleanWallpaper(over: raw) : raw]
        } else {
            captured = try await withThrowingTaskGroup(of: (Int, CGImage).self) { group in
                for (idx, item) in pending.enumerated() {
                    let filter = item.filter
                    let size = item.frameRect.size
                    let scale = item.scale
                    group.addTask {
                        try Task.checkCancellation()
                        let raw = try await snapshot(filter, size: size, scale: scale, window: false, includeCursor: includeCursor)
                        return (idx, cleanWallpaper ? compositeCleanWallpaper(over: raw) : raw)
                    }
                }
                var images = [Int: CGImage]()
                for try await (idx, image) in group { images[idx] = image }
                return images
            }
        }

        let frames: [DisplayFrame] = pending.enumerated().compactMap { idx, item in
            guard let image = captured[idx] else { return nil }
            let sx = CGFloat(image.width) / item.frameRect.width
            let sy = CGFloat(image.height) / item.frameRect.height
            let scaledTargets = item.rawTargets.map {
                WindowTarget(id: $0.id, title: $0.title,
                             rect: CGRect(x: $0.rect.minX * sx, y: $0.rect.minY * sy,
                                          width: $0.rect.width * sx, height: $0.rect.height * sy))
            }
            return DisplayFrame(screen: item.screen, image: image, scale: item.scale, targets: scaledTargets)
        }

        guard !frames.isEmpty else { throw CaptureFailure.noDisplay }
        return (frames, byID)
    }
}
