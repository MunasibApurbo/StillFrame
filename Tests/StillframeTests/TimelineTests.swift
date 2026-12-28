import XCTest
@testable import Stillframe

final class TimelineTests: XCTestCase {
    func testWindowsMatchFullScan() {
        let track = (0...3000).map { CursorSample(t: Double($0 / 2) * 0.25, x: 0.3, y: 0.5, clicked: $0 % 5 == 0) }
        for time in [-1.0, 0, 0.25, 2, 55.75, 100, 375, 400] {
            let expected = track.filter { $0.clicked && $0.t >= time - 2 && $0.t <= time }
            XCTAssertEqual(CursorMath.recentClicks(in: track, at: time, window: 2).map(\.sample), expected)
        }
        XCTAssertTrue(CursorMath.recentClicks(in: track, at: 0, window: 0).isEmpty)
        XCTAssertTrue(CursorMath.samples(in: [], from: 0, through: 1).isEmpty)
    }

    @MainActor func testProjectValidation() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sfrec")
        defer { try? FileManager.default.removeItem(at: folder) }
        var project = RecordingProject(title: "Test", duration: 4, width: 640, height: 480,
            cursorSamples: [.init(t: 2, x: 0, y: 0), .init(t: 1, x: 1, y: 1)], trimEnd: 4)
        try RecordingProject.save(project, to: folder)
        let loaded = try await RecordingProject.load(from: folder)
        XCTAssertEqual(loaded.cursorSamples.map(\.t), [1, 2])
        for name in ["../outside.mov", "", "screen.mov"] {
            project.screenFilename = name
            if name == "screen.mov" { project.width = -1 }
            try RecordingProject.save(project, to: folder)
            do {
                _ = try await RecordingProject.load(from: folder)
                XCTFail("Invalid project was accepted")
            } catch CocoaError.fileReadCorruptFile {}
        }
    }
}
