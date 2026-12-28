import AppKit

enum StitchDirection: String, CaseIterable, Identifiable, Sendable {
    case vertical, horizontal
    var id: Self { self }

    var title: String {
        switch self {
        case .vertical: return "Vertical"
        case .horizontal: return "Horizontal"
        }
    }
}

/// Combines multiple images cleanly into a single stitched canvas and prepares drag-and-drop temp exports.
enum ImageStitcher {
    static func combine(
        _ images: [CGImage],
        direction: StitchDirection = .vertical,
        spacing: CGFloat = 16,
        background: NSColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1)
    ) -> CGImage? {
        ImageFile.stitch(
            images,
            axis: direction == .vertical ? .vertical : .horizontal,
            spacing: spacing,
            background: background.cgColor
        )
    }

    static func writeTemporaryDragFile(
        _ image: CGImage,
        format: ExportFormat = .png,
        quality: CGFloat = 0.94,
        prefix: String = "Stillframe"
    ) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StillframeDrag", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        pruneStaleTempFiles(in: dir)
        let name = ImageFile.suggestedName(prefix: prefix) + "-\(UUID().uuidString)"
        let url = dir.appendingPathComponent(name).appendingPathExtension(format.ext)
        try ImageFile.writeExclusive(image, to: url, format: format, quality: quality)
        return url
    }

    private static func pruneStaleTempFiles(in dir: URL, maxAge: TimeInterval = 3600) {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-maxAge)
        for url in entries {
            if let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               modified < cutoff {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
