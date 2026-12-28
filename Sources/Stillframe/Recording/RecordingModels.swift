import AppKit
import AVFoundation
import Foundation

// MARK: - Recording Project (.sfrec non-destructive bundle)

enum RecordingSourceKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case display, window, area
    var id: Self { self }
    var title: String {
        switch self {
        case .display: return "Screen"
        case .window: return "Window"
        case .area: return "Area"
        }
    }
    var symbol: String {
        switch self {
        case .display: return "display"
        case .window: return "macwindow"
        case .area: return "viewfinder"
        }
    }
}

enum RecordingExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case mp4, mov, gif
    var id: Self { self }
    var title: String {
        switch self {
        case .mp4: return "MP4"
        case .mov: return "MOV"
        case .gif: return "GIF"
        }
    }
    var ext: String { rawValue }
    var fileType: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        case .gif: return .mov
        }
    }
}

enum RecordingResolutionPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case source, p2160, p1080, p720
    var id: Self { self }
    var title: String {
        switch self {
        case .source: return "Source"
        case .p2160: return "4K"
        case .p1080: return "1080p"
        case .p720: return "720p"
        }
    }
    var maxLongEdge: CGFloat? {
        switch self {
        case .source: return nil
        case .p2160: return 3840
        case .p1080: return 1920
        case .p720: return 1280
        }
    }
}

enum ClickEffectStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case none, ripple, rings, spotlight
    var id: Self { self }
    var title: String {
        switch self {
        case .none: return "None"
        case .ripple: return "Ripple"
        case .rings: return "Rings"
        case .spotlight: return "Spot"
        }
    }
}

enum WebcamShape: String, CaseIterable, Identifiable, Codable, Sendable {
    case circle, rounded, abstract
    var id: Self { self }
    var title: String {
        switch self {
        case .circle: return "Circle"
        case .rounded: return "Rounded"
        case .abstract: return "Abstract"
        }
    }

    /// Smooth, balanced asymmetric organic contour shared verbatim between live preview and export.
    static func path(for shape: WebcamShape, in rect: CGRect) -> CGPath {
        switch shape {
        case .circle:
            let r = min(rect.width, rect.height) * 0.5
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        case .rounded:
            let r = min(rect.width, rect.height) * 0.18
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        case .abstract:
            return abstractPath(in: rect)
        }
    }

    /// Sculptural, asymmetric organic cameo built from 24 C1-continuous cubic Bézier segments
    /// (Catmull-Rom tangents over a harmonic polar silhouette). Vector-sharp at 4K, zero wobble or kinks.
    private static func abstractPath(in rect: CGRect) -> CGPath {
        let count = 24
        var raw: [CGPoint] = []
        raw.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count) * 2.0 * .pi
            let r = 1.0 + 0.14 * cos(2.0 * t - 0.85) + 0.13 * sin(3.0 * t - 0.35)
            raw.append(CGPoint(x: r * cos(t), y: r * sin(t)))
        }
        guard let minX = raw.map(\.x).min(), let maxX = raw.map(\.x).max(),
              let minY = raw.map(\.y).min(), let maxY = raw.map(\.y).max() else {
            return CGPath(ellipseIn: rect, transform: nil)
        }
        let spanX = max(0.001, maxX - minX)
        let spanY = max(0.001, maxY - minY)
        let padFactor: CGFloat = 0.96
        let scale = min(rect.width * padFactor / spanX, rect.height * padFactor / spanY)
        let cx = (minX + maxX) * 0.5
        let cy = (minY + maxY) * 0.5
        let pts = raw.map {
            CGPoint(x: rect.midX + ($0.x - cx) * scale, y: rect.midY + ($0.y - cy) * scale)
        }

        let path = CGMutablePath()
        path.move(to: pts[0])
        for i in 0..<count {
            let p0 = pts[(i - 1 + count) % count]
            let p1 = pts[i]
            let p2 = pts[(i + 1) % count]
            let p3 = pts[(i + 2) % count]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6.0, y: p1.y + (p2.y - p0.y) / 6.0)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6.0, y: p2.y - (p3.y - p1.y) / 6.0)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        path.closeSubpath()
        return path
    }
}

enum WebcamCorner: String, CaseIterable, Identifiable, Codable, Sendable {
    case bottomRight, bottomLeft, topRight, topLeft
    var id: Self { self }
    var title: String {
        switch self {
        case .bottomRight: return "Bottom Right"
        case .bottomLeft: return "Bottom Left"
        case .topRight: return "Top Right"
        case .topLeft: return "Top Left"
        }
    }
}

enum RecordingBackgroundKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case suite, gradient, solid
    var id: Self { self }
    var title: String {
        switch self {
        case .suite: return "Suite"
        case .gradient: return "Gradient"
        case .solid: return "Solid"
        }
    }
}

struct CursorSample: Codable, Equatable, Sendable {
    var t: Double
    var x: Double        // normalized 0...1 across captured video
    var y: Double        // normalized 0...1 from top of captured video
    var clicked: Bool
    var isMarker: Bool = false

    init(t: Double, x: Double, y: Double, clicked: Bool = false, isMarker: Bool = false) {
        self.t = t
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
        self.clicked = clicked
        self.isMarker = isMarker
    }
}

struct ZoomSegment: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var start: Double
    var end: Double
    var scale: Double = 1.65       // 1.15 ... 3.0
    var focusX: Double = 0.5       // normalized 0...1
    var focusY: Double = 0.5       // normalized 0...1
    var autoGenerated: Bool = false

    var duration: Double { max(0.1, end - start) }
}

struct SpeedSegment: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var start: Double
    var end: Double
    var rate: Double = 2.0         // 0.5 ... 4.0

    var duration: Double { max(0.1, end - start) }
}

struct CursorEffectConfig: Codable, Equatable, Sendable {
    var enabled: Bool = true
    var scale: Double = 1.15
    var smoothing: Double = 0.55          // 0 ... 1
    var clickEffect: ClickEffectStyle = .ripple
    var clickColorHex: String = "#EFF28B"
    var keepSizeConstant: Bool = true
    var loopCursor: Bool = false
    var hideWhenIdle: Bool = false
}

struct RecordingFrameStyle: Codable, Equatable, Sendable {
    var backgroundKind: RecordingBackgroundKind = .suite
    var preset: BackdropPreset = .slate
    var solidHex: String = "#20271E"
    var padding: Double = 56              // 0 ... 160 px (at 1080p ref)
    var cornerRadius: Double = 20         // 0 ... 48
    var shadow: Double = 0.45             // 0 ... 1
    var blur: Double = 0                  // 0 ... 24
    var aspect: BackdropAspect = .auto
}

struct WebcamOverlayConfig: Codable, Equatable, Sendable {
    var enabled: Bool = true
    var shape: WebcamShape = .circle
    var corner: WebcamCorner = .bottomRight
    var size: Double = 0.20               // fraction of frame short side
    var margin: Double = 24
    var mirror: Bool = true
    var shadow: Double = 0.42
}

struct AudioMixConfig: Codable, Equatable, Sendable {
    var systemVolume: Double = 1.0
    var micVolume: Double = 1.0
    var muted: Bool = false
}

struct RecordingConfig: Codable, Equatable, Sendable {
    var sourceKind: RecordingSourceKind = .area
    var capturesSystemAudio: Bool = true
    var capturesMic: Bool = false
    var capturesWebcam: Bool = false
    var includesSystemCursor: Bool = false
    var countdownSeconds: Int = 0         // 0, 3, 5
    var fps: Int = 60                     // 30 or 60
}

struct RecordingProject: Codable, Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var title: String
    var createdAt: Date = Date()
    var duration: Double
    var width: Int
    var height: Int
    var fps: Double = 60
    var screenFilename: String = "screen.mov"
    var webcamFilename: String? = nil
    var micFilename: String? = nil
    var cursorSamples: [CursorSample] = []
    var trimStart: Double = 0
    var trimEnd: Double
    var zoomSegments: [ZoomSegment] = []
    var speedSegments: [SpeedSegment] = []
    var cursor: CursorEffectConfig = CursorEffectConfig()
    var frame: RecordingFrameStyle = RecordingFrameStyle()
    var webcam: WebcamOverlayConfig = WebcamOverlayConfig()
    var audio: AudioMixConfig = AudioMixConfig()
    var bundleURL: URL? = nil

    enum CodingKeys: String, CodingKey {
        case id, title, createdAt, duration, width, height, fps
        case screenFilename, webcamFilename, micFilename, cursorSamples
        case trimStart, trimEnd, zoomSegments, speedSegments
        case cursor, frame, webcam, audio
    }

    var screenURL: URL? { bundleURL?.appendingPathComponent(screenFilename) }
    var webcamURL: URL? {
        guard let webcamFilename, let bundleURL else { return nil }
        let u = bundleURL.appendingPathComponent(webcamFilename)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    var micURL: URL? {
        guard let micFilename, let bundleURL else { return nil }
        let u = bundleURL.appendingPathComponent(micFilename)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    var effectiveTrimStart: Double { min(max(0, trimStart), max(0, duration - 0.1)) }
    var effectiveTrimEnd: Double { max(effectiveTrimStart + 0.1, min(trimEnd > 0 ? trimEnd : duration, duration)) }

    static func suggestAutoZooms(from samples: [CursorSample], duration: Double) -> [ZoomSegment] {
        guard duration > 1.2 else { return [] }
        let events = samples.filter { $0.clicked || $0.isMarker }.sorted { $0.t < $1.t }
        guard !events.isEmpty else { return [] }

        // Cluster nearby clicks/marks into smooth zoom segments.
        var clusters: [[CursorSample]] = []
        for ev in events {
            if var last = clusters.last, let prev = last.last, ev.t - prev.t < 2.2 {
                last.append(ev)
                clusters[clusters.count - 1] = last
            } else {
                clusters.append([ev])
            }
        }

        var result: [ZoomSegment] = []
        for cluster in clusters {
            guard let first = cluster.first, let last = cluster.last else { continue }
            let start = max(0, first.t - 0.45)
            let end = min(duration, max(first.t + 1.85, last.t + 1.25))
            guard end - start >= 0.9 else { continue }
            let avgX = cluster.reduce(0.0) { $0 + $1.x } / Double(cluster.count)
            let avgY = cluster.reduce(0.0) { $0 + $1.y } / Double(cluster.count)
            if let prev = result.last, start < prev.end + 0.35 {
                // Merge overlapping zooms seamlessly.
                result[result.count - 1].end = max(prev.end, end)
                result[result.count - 1].focusX = (prev.focusX + avgX) * 0.5
                result[result.count - 1].focusY = (prev.focusY + avgY) * 0.5
            } else {
                result.append(ZoomSegment(
                    start: start,
                    end: end,
                    scale: cluster.contains(where: \.isMarker) ? 1.85 : 1.6,
                    focusX: avgX,
                    focusY: avgY,
                    autoGenerated: true
                ))
            }
        }
        return result
    }

    static func save(_ project: RecordingProject, to bundleURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = []
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(project)
        try data.write(to: bundleURL.appendingPathComponent("project.json"), options: .atomic)
    }

    @concurrent static func load(from bundleURL: URL) async throws -> RecordingProject {
        let ext = bundleURL.pathExtension.lowercased()
        if ext == "sfrec" {
            let data = try Data(contentsOf: bundleURL.appendingPathComponent("project.json"))
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var project = try decoder.decode(RecordingProject.self, from: data)
            guard project.width > 0, project.height > 0, project.width <= 32768, project.height <= 32768,
                  project.duration > 0, project.duration < 31_536_000, (0...1000).contains(project.fps),
                  project.fps > 0, (0...1024).contains(project.frame.padding),
                  project.zoomSegments.allSatisfy({ (1...16).contains($0.scale) }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for name in [project.screenFilename, project.webcamFilename, project.micFilename].compactMap({ $0 }) {
                guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0"),
                      bundleURL.appendingPathComponent(name).resolvingSymlinksInPath().deletingLastPathComponent().path
                        == bundleURL.resolvingSymlinksInPath().path else {
                    throw CocoaError(.fileReadCorruptFile)
                }
            }
            // Older recordings may include a clock adjustment during capture.
            if zip(project.cursorSamples, project.cursorSamples.dropFirst()).contains(where: { $0.t > $1.t }) {
                project.cursorSamples.sort { $0.t < $1.t }
            }
            project.bundleURL = bundleURL
            return project
        }
        // Import an existing standalone video file (.mov / .mp4 / .m4v) into a fresh project.
        let asset = AVURLAsset(url: bundleURL)
        let validDuration = try await asset.load(.duration).seconds
        guard validDuration.isFinite, validDuration > 0,
              let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let (size, transform, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let transformed = size.applying(transform)
        guard let width = Int(exactly: abs(transformed.width).rounded()),
              let height = Int(exactly: abs(transformed.height).rounded()),
              width >= 2, height >= 2 else { throw CocoaError(.fileReadCorruptFile) }
        let fps = rate.isFinite && rate > 0 ? Double(rate) : 30
        var project = RecordingProject(
            title: bundleURL.deletingPathExtension().lastPathComponent,
            duration: validDuration,
            width: width,
            height: height,
            fps: fps,
            screenFilename: bundleURL.lastPathComponent,
            trimStart: 0,
            trimEnd: validDuration
        )
        project.bundleURL = bundleURL.deletingLastPathComponent()
        return project
    }

    static func createSuggestedBundleURL(in folder: URL) -> URL {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Stillframe Recording \(fmt.string(from: Date()))"
        var candidate = folder.appendingPathComponent("\(base).sfrec", isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n).sfrec", isDirectory: true)
            n += 1
        }
        return candidate
    }
}

struct SavedRecording: Codable, Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    let duration: Double
    let width: Int
    let height: Int
    var id: URL { url }
    var title: String { url.deletingPathExtension().lastPathComponent }

    var formattedDuration: String {
        let total = max(0, Int(duration.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Cursor Smoothing & Camera Evaluation Helpers

enum CursorMath {
    static func easeInOutCubic(_ t: Double) -> Double {
        let c = min(max(t, 0), 1)
        return c < 0.5 ? 4 * c * c * c : 1 - pow(-2 * c + 2, 3) / 2
    }

    static func smoothedSamples(_ samples: [CursorSample], amount: Double) -> [CursorSample] {
        guard amount > 0.01, samples.count > 2 else { return samples }
        let alpha = max(0.06, 1.0 - min(max(amount, 0), 0.96) * 0.88)
        var out: [CursorSample] = []
        out.reserveCapacity(samples.count)
        var sx = samples[0].x
        var sy = samples[0].y
        out.append(samples[0])
        for i in 1..<samples.count {
            let s = samples[i]
            sx += (s.x - sx) * alpha
            sy += (s.y - sy) * alpha
            out.append(CursorSample(t: s.t, x: sx, y: sy, clicked: s.clicked, isMarker: s.isMarker))
        }
        return out
    }

    static func samplePosition(
        in samples: [CursorSample],
        at time: Double,
        loopStart: Double = 0,
        loopEnd: Double = 0,
        loopCursor: Bool = false
    ) -> CGPoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if loopCursor, loopEnd - loopStart > 0.8, time >= loopEnd - 0.45 {
            let p = easeInOutCubic((time - (loopEnd - 0.45)) / 0.45)
            let from = rawPosition(in: samples, at: loopEnd - 0.45) ?? CGPoint(x: last.x, y: last.y)
            let to = rawPosition(in: samples, at: loopStart) ?? CGPoint(x: first.x, y: first.y)
            return CGPoint(x: from.x + (to.x - from.x) * p, y: from.y + (to.y - from.y) * p)
        }
        return rawPosition(in: samples, at: time)
    }

    private static func rawPosition(in samples: [CursorSample], at time: Double) -> CGPoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if time <= first.t { return CGPoint(x: first.x, y: first.y) }
        if time >= last.t { return CGPoint(x: last.x, y: last.y) }
        var lo = 0, hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if samples[mid].t <= time { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        let span = max(0.0001, b.t - a.t)
        let f = min(max((time - a.t) / span, 0), 1)
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }

    static func cameraTransform(at time: Double, segments: [ZoomSegment]) -> (scale: Double, focusX: Double, focusY: Double) {
        let ramp = 0.42
        var bestScale = 1.0
        var fx = 0.5
        var fy = 0.5
        for seg in segments where time >= seg.start && time <= seg.end {
            let enter = easeInOutCubic((time - seg.start) / ramp)
            let exit = easeInOutCubic((seg.end - time) / ramp)
            let weight = min(enter, exit)
            let s = 1.0 + (max(1.0, seg.scale) - 1.0) * weight
            if s > bestScale {
                bestScale = s
                fx = seg.focusX
                fy = seg.focusY
            }
        }
        return (bestScale, min(max(fx, 0), 1), min(max(fy, 0), 1))
    }

    static func activeSpeedRate(at time: Double, segments: [SpeedSegment]) -> Double {
        for seg in segments where time >= seg.start && time <= seg.end {
            return max(0.25, min(seg.rate, 4.0))
        }
        return 1.0
    }

    // Seek to the start of the interval instead of scanning the entire recording per frame.
    static func samples(in track: [CursorSample], from start: Double, through end: Double) -> ArraySlice<CursorSample> {
        var lo = 0, hi = track.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if track[mid].t < start { lo = mid + 1 } else { hi = mid }
        }
        var stop = lo
        while stop < track.count, track[stop].t <= end { stop += 1 }
        return track[lo..<stop]
    }

    static func recentClicks(in samples: [CursorSample], at time: Double, window: Double = 0.55) -> [(sample: CursorSample, age: Double)] {
        var result: [(CursorSample, Double)] = []
        guard window > 0 else { return [] }
        for s in Self.samples(in: samples, from: time - window, through: time) where s.clicked {
            result.append((s, (time - s.t) / window))
        }
        return result
    }
}

extension NSColor {
    convenience init?(hexString: String) {
        var clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
