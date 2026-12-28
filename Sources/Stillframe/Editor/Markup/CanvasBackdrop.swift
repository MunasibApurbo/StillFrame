import AppKit
import CoreImage

enum BackdropPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case alpine, aurora, ocean, sunset, slate, midnight, paper
    var id: Self { self }

    var title: String {
        switch self {
        case .alpine: return "Alpine"
        case .aurora: return "Aurora"
        case .ocean: return "Ocean"
        case .sunset: return "Sunset"
        case .slate: return "Slate"
        case .midnight: return "Midnight"
        case .paper: return "Paper"
        }
    }

    var colors: [CGColor] {
        switch self {
        case .alpine:
            return [CGColor(srgbRed: 0.14, green: 0.20, blue: 0.32, alpha: 1),
                    CGColor(srgbRed: 0.86, green: 0.58, blue: 0.45, alpha: 1)]
        case .aurora:
            return [CGColor(srgbRed: 0.14, green: 0.76, blue: 0.66, alpha: 1),
                    CGColor(srgbRed: 0.26, green: 0.42, blue: 0.92, alpha: 1),
                    CGColor(srgbRed: 0.58, green: 0.26, blue: 0.88, alpha: 1)]
        case .ocean:
            return [CGColor(srgbRed: 0.06, green: 0.34, blue: 0.68, alpha: 1),
                    CGColor(srgbRed: 0.18, green: 0.72, blue: 0.86, alpha: 1)]
        case .sunset:
            return [CGColor(srgbRed: 0.98, green: 0.44, blue: 0.38, alpha: 1),
                    CGColor(srgbRed: 0.96, green: 0.74, blue: 0.30, alpha: 1),
                    CGColor(srgbRed: 0.52, green: 0.24, blue: 0.62, alpha: 1)]
        case .slate:
            return [CGColor(srgbRed: 0.26, green: 0.30, blue: 0.38, alpha: 1),
                    CGColor(srgbRed: 0.14, green: 0.16, blue: 0.21, alpha: 1)]
        case .midnight:
            return [CGColor(srgbRed: 0.07, green: 0.08, blue: 0.12, alpha: 1),
                    CGColor(srgbRed: 0.16, green: 0.14, blue: 0.26, alpha: 1)]
        case .paper:
            return [CGColor(srgbRed: 0.96, green: 0.96, blue: 0.98, alpha: 1),
                    CGColor(srgbRed: 0.89, green: 0.91, blue: 0.95, alpha: 1)]
        }
    }
}

enum BackdropAspect: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto, ratio16x9, ratio4x3, ratio1x1, ratio9x16
    var id: Self { self }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        case .ratio1x1: return "1:1"
        case .ratio9x16: return "9:16"
        }
    }

    var ratio: CGFloat? {
        switch self {
        case .auto: return nil
        case .ratio16x9: return 16.0 / 9.0
        case .ratio4x3: return 4.0 / 3.0
        case .ratio1x1: return 1.0
        case .ratio9x16: return 9.0 / 16.0
        }
    }
}

struct CanvasBackdrop: Equatable, Codable, Sendable {
    var enabled: Bool = false
    var preset: BackdropPreset = .aurora
    var padding: CGFloat = 48
    var cornerRadius: CGFloat = 16
    var shadow: CGFloat = 0.45
    var aspect: BackdropAspect = .auto
    var customRGB: [Double]? = nil

    init(
        enabled: Bool = false,
        preset: BackdropPreset = .aurora,
        padding: CGFloat = 48,
        cornerRadius: CGFloat = 16,
        shadow: CGFloat = 0.45,
        aspect: BackdropAspect = .auto,
        customRGB: [Double]? = nil
    ) {
        self.enabled = enabled
        self.preset = preset
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.shadow = shadow
        self.aspect = aspect
        self.customRGB = customRGB
    }

    var isLightBackground: Bool {
        if let rgb = customRGB, rgb.count >= 3 {
            let luminance = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]
            return luminance > 0.72
        }
        return preset == .paper
    }

    func outputGeometry(for contentSize: CGSize, scale: CGFloat = 1) -> (canvasSize: CGSize, contentRect: CGRect) {
        guard enabled else {
            return (contentSize, CGRect(origin: .zero, size: contentSize))
        }
        let pad = (padding * max(1, scale)).rounded()
        var w = contentSize.width + pad * 2
        var h = contentSize.height + pad * 2
        if let targetRatio = aspect.ratio, targetRatio > 0 {
            let current = w / max(1, h)
            if current < targetRatio {
                w = (h * targetRatio).rounded()
            } else if current > targetRatio {
                h = (w / targetRatio).rounded()
            }
        }
        let rect = CGRect(x: ((w - contentSize.width) / 2).rounded(),
                          y: ((h - contentSize.height) / 2).rounded(),
                          width: contentSize.width,
                          height: contentSize.height)
        return (CGSize(width: w, height: h), rect)
    }

    private static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    // CGGradient instances are immutable after creation.
    private nonisolated(unsafe) static let presetGradients: [BackdropPreset: CGGradient] = {
        var map: [BackdropPreset: CGGradient] = [:]
        for preset in BackdropPreset.allCases {
            if let gradient = CGGradient(colorsSpace: srgbSpace, colors: preset.colors as CFArray, locations: nil) {
                map[preset] = gradient
            }
        }
        return map
    }()

    func drawBackground(in context: CGContext, size: CGSize, flipped: Bool = false) {
        let full = CGRect(origin: .zero, size: size)
        if let rgb = customRGB, rgb.count >= 3 {
            let color = CGColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: rgb.count > 3 ? rgb[3] : 1)
            context.setFillColor(color)
            context.fill(full)
            return
        }
        if preset == .alpine,
           let sample = ImageFile.cachedSampleImage(maxSize: 1600) {
            let scale = max(size.width / CGFloat(sample.width), size.height / CGFloat(sample.height))
            let drawW = CGFloat(sample.width) * scale
            let drawH = CGFloat(sample.height) * scale
            context.saveGState()
            if flipped {
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
            }
            context.draw(sample, in: CGRect(x: (size.width - drawW) / 2, y: (size.height - drawH) / 2, width: drawW, height: drawH))
            context.restoreGState()
            return
        }

        if let gradient = Self.presetGradients[preset] {
            let start = flipped ? CGPoint(x: full.minX, y: full.minY) : CGPoint(x: full.minX, y: full.maxY)
            let end = flipped ? CGPoint(x: full.maxX, y: full.maxY) : CGPoint(x: full.maxX, y: full.minY)
            context.drawLinearGradient(
                gradient,
                start: start,
                end: end,
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }
    }
}


final class EffectCache: @unchecked Sendable {
    static let shared = EffectCache()
    private let cache: NSCache<NSString, CGImage> = {
        let c = NSCache<NSString, CGImage>()
        c.countLimit = 32
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    func image(forKey key: String) -> CGImage? {
        lock.withLock { cache.object(forKey: key as NSString) }
    }

    func store(_ image: CGImage, forKey key: String) {
        let cost = image.bytesPerRow * image.height
        lock.withLock { cache.setObject(image, forKey: key as NSString, cost: cost) }
    }

    func clear() {
        lock.withLock { cache.removeAllObjects() }
    }
}
