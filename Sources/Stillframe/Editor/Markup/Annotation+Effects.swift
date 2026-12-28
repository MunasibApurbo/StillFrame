import AppKit
import CoreImage

extension Annotation {
    func drawMosaic(in context: CGContext, box: CGRect, source: CGImage?, sourceID: UUID?, useCache: Bool) {
        guard box.width >= 2, box.height >= 2 else { return }
        guard let source else {
            context.setFillColor(NSColor.black.withAlphaComponent(0.92).cgColor)
            context.fill(box)
            return
        }
        let sourceBounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let sampleBox = box.integral.intersection(sourceBounds)
        guard !sampleBox.isNull, sampleBox.width >= 1, sampleBox.height >= 1 else { return }
        let block = max(6.0, (strength ?? width) * 2.4)
        let cacheKey = sourceID.map {
            "mosaic:\($0.uuidString):\(source.width)x\(source.height):\(Int(sampleBox.minX)):\(Int(sampleBox.minY)):\(Int(sampleBox.width)):\(Int(sampleBox.height)):\(Int(block.rounded()))"
        }
        let mosaic: CGImage
        if useCache, let cacheKey, let cached = EffectCache.shared.image(forKey: cacheKey) {
            mosaic = cached
        } else {
            guard let region = source.cropping(to: sampleBox) else { return }
            let cols = max(1, Int((sampleBox.width / block).rounded(.up)))
            let rows = max(1, Int((sampleBox.height / block).rounded(.up)))
            let space = ImageFile.rgbColorSpace(for: source)
            guard let tiny = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            tiny.interpolationQuality = .low
            tiny.draw(region, in: CGRect(x: 0, y: 0, width: cols, height: rows))
            guard let generated = tiny.makeImage() else { return }
            if useCache, let cacheKey {
                EffectCache.shared.store(generated, forKey: cacheKey)
            }
            mosaic = generated
        }
        context.saveGState()
        context.clip(to: box)
        context.translateBy(x: sampleBox.minX, y: sampleBox.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .none
        context.draw(mosaic, in: CGRect(origin: .zero, size: sampleBox.size))
        context.restoreGState()
    }

    static func blurredSourceImage(source: CGImage, sourceID: UUID?, radius: CGFloat, maxDimension: CGFloat = 1200) -> CGImage? {
        let key = sourceID.map {
            "blur-src:\($0.uuidString):\(source.width)x\(source.height):\(radius):\(maxDimension)"
        }
        if let key, let cached = EffectCache.shared.image(forKey: key) {
            return cached
        }
        let sw = CGFloat(source.width), sh = CGFloat(source.height)
        let dimScale = min(1.0, maxDimension / max(1, max(sw, sh)))
        let radiusScale = radius > 5 ? max(0.22, min(1.0, 6.0 / radius)) : 1.0
        let scale = min(dimScale, radiusScale)
        let ciInput = CIImage(cgImage: source)
        let scaled = scale < 0.99
            ? ciInput.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : ciInput
        let blurred = scaled.clampedToExtent()
            .applyingGaussianBlur(sigma: radius * scale)
            .cropped(to: scaled.extent)
        let space = ImageFile.rgbColorSpace(for: source)
        guard let output = EffectCache.shared.ciContext.createCGImage(blurred, from: scaled.extent, format: .RGBA8, colorSpace: space) else {
            return nil
        }
        if let key {
            EffectCache.shared.store(output, forKey: key)
        }
        return output
    }

    func drawBlur(in context: CGContext, box: CGRect, source: CGImage?, sourceID: UUID?, useCache: Bool) {
        guard box.width >= 2, box.height >= 2 else { return }
        guard let source else {
            context.setFillColor(NSColor.gray.withAlphaComponent(0.6).cgColor)
            context.fill(box)
            return
        }
        let sourceBounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let sampleBox = box.integral.intersection(sourceBounds)
        guard !sampleBox.isNull, sampleBox.width >= 1, sampleBox.height >= 1 else { return }
        let radius = max(4.0, (strength ?? width) * 2.8)
        let blurredPatch: CGImage?
        if !useCache {
            if let blurredFull = Self.blurredSourceImage(source: source, sourceID: sourceID, radius: radius, maxDimension: 1200) {
                let sw = CGFloat(source.width), sh = CGFloat(source.height)
                let bw = CGFloat(blurredFull.width), bh = CGFloat(blurredFull.height)
                let sx = bw / max(1, sw), sy = bh / max(1, sh)
                let cropInFull = CGRect(
                    x: sampleBox.minX * sx,
                    y: sampleBox.minY * sy,
                    width: max(1, sampleBox.width * sx),
                    height: max(1, sampleBox.height * sy)
                ).integral.intersection(CGRect(x: 0, y: 0, width: bw, height: bh))
                blurredPatch = !cropInFull.isNull ? blurredFull.cropping(to: cropInFull) : nil
            } else {
                blurredPatch = nil
            }
        } else {
            let cacheKey = sourceID.map {
                "blur:\($0.uuidString):\(source.width)x\(source.height):\(Int(sampleBox.minX)):\(Int(sampleBox.minY)):\(Int(sampleBox.width)):\(Int(sampleBox.height)):\(Int(radius.rounded()))"
            }
            if let cacheKey, let cached = EffectCache.shared.image(forKey: cacheKey) {
                blurredPatch = cached
            } else {
                let pad = min(140, ceil(radius * 2.5))
                let expanded = sampleBox.insetBy(dx: -pad, dy: -pad).intersection(sourceBounds)
                guard !expanded.isNull, let region = source.cropping(to: expanded) else { return }
                let area = expanded.width * expanded.height
                let factor: CGFloat = (radius > 8 && area > 120_000) ? max(0.3, min(1.0, 8.0 / radius)) : 1.0
                let ciInput = CIImage(cgImage: region)
                let scaled = factor < 0.99
                    ? ciInput.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
                    : ciInput
                let blurred = scaled.clampedToExtent()
                    .applyingGaussianBlur(sigma: radius * factor)
                    .cropped(to: scaled.extent)
                let dx = sampleBox.minX - expanded.minX
                let dyBottom = expanded.maxY - sampleBox.maxY
                let targetExtent = CGRect(
                    x: dx * factor,
                    y: dyBottom * factor,
                    width: max(1, sampleBox.width * factor),
                    height: max(1, sampleBox.height * factor)
                ).intersection(scaled.extent)
                let space = ImageFile.rgbColorSpace(for: source)
                guard !targetExtent.isNull,
                      let output = EffectCache.shared.ciContext.createCGImage(blurred, from: targetExtent, format: .RGBA8, colorSpace: space) else { return }
                if let cacheKey {
                    EffectCache.shared.store(output, forKey: cacheKey)
                }
                blurredPatch = output
            }
        }
        guard let blurredImage = blurredPatch else { return }
        let path = Self.regionPath(in: box, shape: shape, cornerRadius: max(6, radius * 0.55))
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.saveGState()
        context.translateBy(x: sampleBox.minX, y: sampleBox.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(blurredImage, in: CGRect(origin: .zero, size: sampleBox.size))
        context.restoreGState()
        if frostedStyle {
            context.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
            context.fill(box)
        }
        context.restoreGState()
        if frostedStyle {
            context.saveGState()
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.34).cgColor)
            context.setLineWidth(max(1.0, min(2.2, (strength ?? width) * 0.35)))
            context.addPath(path)
            context.strokePath()
            context.restoreGState()
        }
    }
}
