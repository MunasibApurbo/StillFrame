import ImageIO
import AVFoundation
import XCTest
@testable import Stillframe

@MainActor final class WriterTests: XCTestCase {
    func testEmptyRecordingDoesNotSucceed() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        let bridge = StreamWriterBridge()
        bridge.configure(writer: writer, videoInput: input, audioInput: nil)
        let error = await bridge.finish()
        XCTAssertNotNil(error)
        XCTAssertEqual(writer.status, .cancelled)
        let duplicate = await bridge.finish()
        XCTAssertNotNil(duplicate)
    }
}

extension WriterTests {
    func testVideoSurvivesPauseAndResume() async throws {
        let stress = ProcessInfo.processInfo.environment["STILLFRAME_TEST_4K"] == "1"
        let width = stress ? 3840 : 320, height = stress ? 2160 : 180
        let seconds = Int(ProcessInfo.processInfo.environment["STILLFRAME_TEST_SECONDS"] ?? "") ?? 10
        let count = stress ? 60 * min(1800, max(seconds, 1)) : 12
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        let bridge = StreamWriterBridge()
        bridge.configure(writer: writer, videoInput: input, audioInput: nil)
        // Cycle immutable frames. The encoder may still own earlier buffers.
        let frames = try (0..<4).map { index -> CVPixelBuffer in
            var pixel: CVPixelBuffer?
            let rc = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &pixel)
            XCTAssertEqual(rc, kCVReturnSuccess)
            let frame = try XCTUnwrap(pixel)
            CVPixelBufferLockBaseAddress(frame, [])
            memset(CVPixelBufferGetBaseAddress(frame), 128, CVPixelBufferGetDataSize(frame))
            let start = CVPixelBufferGetBaseAddress(frame)!.advanced(by: index * width / 4 * 4)
            for y in 0..<height {
                memset(start.advanced(by: y * CVPixelBufferGetBytesPerRow(frame)), 224, width)
            }
            CVPixelBufferUnlockBaseAddress(frame, [])
            return frame
        }
        var desc: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frames[0], formatDescriptionOut: &desc), noErr)
        let format = try XCTUnwrap(desc)
        for i in 0...count {
            if i == count / 2 { bridge.setPaused(true) }
            if i == count / 2 + 1 { bridge.setPaused(false) }
            let deadline = ContinuousClock.now + .seconds(3)
            while !input.isReadyForMoreMediaData {
                guard ContinuousClock.now < deadline else { return XCTFail("Encoder stalled") }
                try await Task.sleep(for: .milliseconds(2))
            }
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 60),
                                            presentationTimeStamp: CMTime(value: Int64(i), timescale: 60),
                                            decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frames[i % frames.count],
                formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
            XCTAssertEqual(status, noErr)
            bridge.append(try XCTUnwrap(sample), type: .screen)
        }
        let failure = await bridge.finish()
        XCTAssertNil(failure)
        let imported = try await RecordingProject.load(from: url)
        XCTAssertEqual(imported.width, width)
        XCTAssertEqual(imported.height, height)
        XCTAssertEqual(imported.fps, 60, accuracy: 0.1)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, Double(count) / 60, accuracy: 0.005)
        if !stress {
            let folder = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let target = folder.appendingPathComponent("export.mp4")
            do {
                try await RecordingCompositor.export(project: imported, to: url, format: .mov,
                    resolution: .source, fps: 30, isDark: false, progress: { _ in }, isCancelled: { false })
                XCTFail("Source must be preserved")
            } catch { XCTAssertEqual((error as NSError).code, 6) }
            let previous = Data("previous content".utf8)
            try previous.write(to: target)
            do {
                try await RecordingCompositor.export(project: imported, to: target, format: .mp4,
                    resolution: .source, fps: 30, isDark: false, progress: { _ in }, isCancelled: { true })
                XCTFail("Expected cancellation")
            } catch is CancellationError {}
            XCTAssertEqual(try Data(contentsOf: target), previous)
            try await RecordingCompositor.export(project: imported, to: target, format: .mp4,
                resolution: .source, fps: 30, isDark: false, progress: { _ in }, isCancelled: { false })
            let movie = try await RecordingProject.load(from: target)
            XCTAssertGreaterThan(movie.duration, 0)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["export.mp4"])
            let gif = folder.appendingPathComponent("preview.gif")
            try await RecordingCompositor.export(project: imported, to: gif, format: .gif,
                resolution: .source, fps: 15, isDark: false, progress: { _ in }, isCancelled: { false })
            let images = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
            XCTAssertGreaterThan(CGImageSourceGetCount(images), 1)
        }
    }

    func testRecordingSpaceReserve() {
        XCTAssertThrowsError(try ScreenRecorderEngine.requireRecordingCapacity(1))
        XCTAssertNoThrow(try ScreenRecorderEngine.requireRecordingCapacity(256 * 1024 * 1024))
        XCTAssertNoThrow(try ScreenRecorderEngine.requireRecordingCapacity(nil))
    }
}
