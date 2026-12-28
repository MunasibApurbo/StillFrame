import AppKit
import ImageIO
import os
import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case png = "PNG", jpeg = "JPEG", heic = "HEIC"
    var id: Self { self }
    var ext: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        }
    }
    var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        }
    }
    var supportsQuality: Bool { self != .png }
}

enum FileFailure: LocalizedError {
    case encode, read, crop
    var errorDescription: String? {
        switch self {
        case .encode: return "Could not encode image."
        case .read: return "Could not open image."
        case .crop: return "Select an area first."
        }
    }
}

/// Caches decoded capture thumbnails keyed by requested max size, capture timestamp, and URL.
@MainActor final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()
    private var pending: [String: Task<CGImage?, Never>] = [:]
    private var revision: UInt64 = 0

    init() {
        cache.countLimit = 48
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    private func cacheKey(for item: SavedCapture, maxSize: Int) -> NSString {
        "\(maxSize):\(item.date.timeIntervalSinceReferenceDate):\(item.url.standardizedFileURL.absoluteString)" as NSString
    }

    func remove(for item: SavedCapture) {
        let suffix = ":\(item.date.timeIntervalSinceReferenceDate):\(item.url.standardizedFileURL.absoluteString)"
        for key in pending.keys where key.hasSuffix(suffix) {
            pending.removeValue(forKey: key)?.cancel()
        }
        for size in [160, 240, 320, 340, 480] {
            cache.removeObject(forKey: cacheKey(for: item, maxSize: size))
        }
    }

    func cachedThumbnail(for item: SavedCapture, maxSize: Int = 340) -> CGImage? {
        cache.object(forKey: cacheKey(for: item, maxSize: maxSize))
    }

    func thumbnail(for item: SavedCapture, maxSize: Int = 340) async -> CGImage? {
        let key = cacheKey(for: item, maxSize: maxSize)
        if let hit = cache.object(forKey: key) { return hit }
        let keyString = key as String
        let startedAt = revision
        if let job = pending[keyString] {
            let image = await job.value
            return revision == startedAt ? image : nil
        }

        let url = item.url
        let job = Task { await ImageFile.decode(url, maxSize: maxSize) }
        pending[keyString] = job
        let image = await job.value
        guard revision == startedAt else { return nil }
        pending[keyString] = nil
        if let image {
            cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        }
        return image
    }

    func clear() {
        revision &+= 1
        for task in pending.values { task.cancel() }
        pending.removeAll()
        cache.removeAllObjects()
    }
}

/// Handles concurrent image decoding, encoding, and collision-free atomic file saving.
enum ImageFile {
    static let sampleURL = Bundle.main.url(forResource: "AlpineLight", withExtension: "jpg")
        ?? Bundle.module.url(forResource: "AlpineLight", withExtension: "jpg")!

    private static let timestampFormatter = OSAllocatedUnfairLock<DateFormatter>(initialState: {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter
    }())

    // NSCache is documented thread-safe across queues; bound size so macOS can evict under pressure.
    private nonisolated(unsafe) static let sampleCache: NSCache<NSNumber, CGImage> = {
        let cache = NSCache<NSNumber, CGImage>()
        cache.countLimit = 4
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    static func clearSampleCache() {
        sampleCache.removeAllObjects()
    }

    static func cachedSampleImage(maxSize: Int = 1600) -> CGImage? {
        let key = NSNumber(value: max(1, maxSize))
        if let hit = sampleCache.object(forKey: key) { return hit }
        guard let loaded = load(sampleURL, maxSize: key.intValue) else { return nil }
        sampleCache.setObject(loaded, forKey: key, cost: loaded.bytesPerRow * loaded.height)
        return loaded
    }

    @MainActor static func cachedSampleIfReady(maxSize: Int = 760) -> CGImage? {
        sampleCache.object(forKey: NSNumber(value: max(1, maxSize)))
    }

    @MainActor static func sampleBackdrop(maxSize: Int = 760) async -> CGImage? {
        let key = NSNumber(value: max(1, maxSize))
        if let hit = sampleCache.object(forKey: key) { return hit }
        guard let decoded = await decode(sampleURL, maxSize: key.intValue) else { return nil }
        sampleCache.setObject(decoded, forKey: key, cost: decoded.bytesPerRow * decoded.height)
        return decoded
    }

    @concurrent static func decode(_ url: URL, maxSize: Int? = nil) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return load(url, maxSize: maxSize)
    }

    static func load(_ url: URL, maxSize: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let size: Int
        if let maxSize {
            size = maxSize
        } else {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            size = max(properties?[kCGImagePropertyPixelWidth] as? Int ?? 1,
                       properties?[kCGImagePropertyPixelHeight] as? Int ?? 1)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldCache: false
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static let maxOutputDimension = 24_000

    private static func encode(_ image: CGImage, as format: ExportFormat, quality: CGFloat,
                               to makeDestination: (CFString, Int, CFDictionary?) -> CGImageDestination?) throws {
        guard let destination = makeDestination(format.type.identifier as CFString, 1, nil) else {
            throw FileFailure.encode
        }
        let clampedQuality = min(1, max(0, quality))
        let options: [CFString: Any] = format.supportsQuality ? [kCGImageDestinationLossyCompressionQuality: clampedQuality] : [:]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FileFailure.encode }
    }

    static func data(_ image: CGImage, as format: ExportFormat, quality: CGFloat = 0.94) throws -> Data {
        let data = NSMutableData()
        try encode(image, as: format, quality: quality) { type, count, options in
            CGImageDestinationCreateWithData(data, type, count, options)
        }
        return data as Data
    }

    static func tiffData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.tiff.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func writeExclusive(_ image: CGImage, to url: URL, format: ExportFormat, quality: CGFloat = 0.94) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        if fd < 0 {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: url.path])
        }
        close(fd)
        var cleanup = true
        defer { if cleanup { try? FileManager.default.removeItem(at: url) } }
        try encode(image, as: format, quality: quality) { type, count, options in
            CGImageDestinationCreateWithURL(url as CFURL, type, count, options)
        }
        cleanup = false
    }

    static func suggestedName(prefix: String = "Stillframe", at date: Date = Date()) -> String {
        let stamp = timestampFormatter.withLock { $0.string(from: date) }
        var clean = prefix
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        while clean.hasPrefix(".") { clean.removeFirst() }
        if clean.count > 120 { clean = String(clean.prefix(120)) }
        return (clean.isEmpty ? "" : clean + " ") + stamp
    }

    private static func writeStaged(_ image: CGImage, in folder: URL, format: ExportFormat, quality: CGFloat) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = folder.appendingPathComponent(".stillframe-" + UUID().uuidString)
        let fd = open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o666))
        if fd < 0 {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: staged.path])
        }
        close(fd)
        do {
            try encode(image, as: format, quality: quality) { type, count, options in
                CGImageDestinationCreateWithURL(staged as CFURL, type, count, options)
            }
            return staged
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    @concurrent static func write(_ image: CGImage, to url: URL, format: ExportFormat, quality: CGFloat = 0.94) async throws {
        let staged = try writeStaged(image, in: url.deletingLastPathComponent(), format: format, quality: quality)
        var cleanupStaged = true
        defer { if cleanupStaged { try? FileManager.default.removeItem(at: staged) } }
        if rename(staged.path, url.path) != 0 {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: url.path])
        }
        cleanupStaged = false
    }

    @concurrent static func quickSave(_ image: CGImage, to folder: URL, format: ExportFormat,
                                      quality: CGFloat = 0.94, prefix: String = "Stillframe", date: Date = Date()) async throws -> URL {
        try save(image, to: folder, format: format, quality: quality, prefix: prefix, date: date)
    }

    static func save(_ image: CGImage, to folder: URL, format: ExportFormat,
                     quality: CGFloat = 0.94, prefix: String = "Stillframe", date: Date = Date()) throws -> URL {
        let staged = try writeStaged(image, in: folder, format: format, quality: quality)
        var cleanupStaged = true
        defer { if cleanupStaged { try? FileManager.default.removeItem(at: staged) } }
        let base = suggestedName(prefix: prefix, at: date)
        var index = 1
        while true {
            let suffix = index == 1 ? "" : " (\(index))"
            let url = folder.appendingPathComponent(base + suffix).appendingPathExtension(format.ext)
            if renamex_np(staged.path, url.path, UInt32(RENAME_EXCL)) == 0 {
                cleanupStaged = false
                return url
            }
            let code = errno
            if code == EEXIST { index += 1; continue }
            if code == ENOTSUP {
                do {
                    try FileManager.default.moveItem(at: staged, to: url)
                    cleanupStaged = false
                    return url
                } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                    index += 1; continue
                }
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    private static let fallbackSRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func rgbColorSpace(for image: CGImage) -> CGColorSpace {
        if let sourceSpace = image.colorSpace, sourceSpace.model == .rgb, sourceSpace.supportsOutput {
            return sourceSpace
        }
        return fallbackSRGB
    }

    enum StitchAxis: String, CaseIterable, Sendable {
        case vertical, horizontal
    }

    /// Combines multiple images sequentially along the chosen axis, centered on the cross axis.
    static func stitch(
        _ images: [CGImage],
        axis: StitchAxis = .vertical,
        spacing: CGFloat = 0,
        background: CGColor? = nil
    ) -> CGImage? {
        guard !images.isEmpty else { return nil }
        if images.count == 1 { return images[0] }
        let gap = max(0, Int(spacing.rounded()))
        let (totalGap, gapOverflow) = gap.multipliedReportingOverflow(by: images.count - 1)
        guard !gapOverflow else { return nil }
        let totalW: Int
        let totalH: Int
        switch axis {
        case .vertical:
            totalW = images.map(\.width).max() ?? 1
            let sum = images.reduce(0) { $0 + $1.height }
            let (withGap, overflow) = sum.addingReportingOverflow(totalGap)
            guard !overflow else { return nil }
            totalH = withGap
        case .horizontal:
            let sum = images.reduce(0) { $0 + $1.width }
            let (withGap, overflow) = sum.addingReportingOverflow(totalGap)
            guard !overflow else { return nil }
            totalW = withGap
            totalH = images.map(\.height).max() ?? 1
        }
        guard totalW >= 1, totalH >= 1, totalW <= maxOutputDimension, totalH <= maxOutputDimension else { return nil }

        let space = rgbColorSpace(for: images[0])
        guard let ctx = CGContext(
            data: nil, width: totalW, height: totalH,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        if let background {
            ctx.setFillColor(background)
            ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
        }

        var cursor = 0
        for image in images {
            switch axis {
            case .vertical:
                let x = (totalW - image.width) / 2
                let y = totalH - cursor - image.height
                ctx.draw(image, in: CGRect(x: x, y: y, width: image.width, height: image.height))
                cursor += image.height + gap
            case .horizontal:
                let x = cursor
                let y = (totalH - image.height) / 2
                ctx.draw(image, in: CGRect(x: x, y: y, width: image.width, height: image.height))
                cursor += image.width + gap
            }
        }
        return ctx.makeImage()
    }
}
