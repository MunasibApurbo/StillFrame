import CoreGraphics
import XCTest
@testable import Stillframe

final class ScrollPerformanceTests: XCTestCase {
    func testSmallScrollSteps() throws {
        let width = 1440, height = 1200, step = 80, count = 21
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height + step * (count - 1),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for y in stride(from: 0, to: context.height, by: 10) {
            for x in stride(from: 0, to: width, by: 40) {
                let shade = CGFloat((x * 31 + y * 47 + x * y) % 257) / 256
                context.setFillColor(gray: shade, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 40, height: 10))
            }
        }
        let source = try XCTUnwrap(context.makeImage())
        let frames = try (0..<count).map { i in
            try XCTUnwrap(source.cropping(to: CGRect(x: 0, y: i * step, width: width, height: height)))
        }
        let stitcher = ScrollStitcher()
        let start = ContinuousClock.now
        for frame in frames { XCTAssertTrue(stitcher.append(frame)) }
        print("Scroll append (21 frames): \(start.duration(to: .now))")
        XCTAssertEqual(stitcher.totalHeight, source.height)
        let result = try XCTUnwrap(stitcher.finish())
        XCTAssertEqual(result.height, source.height)
        for seam in stride(from: height, to: source.height, by: step) {
            for y in [seam - 1, seam, seam + step - 1] {
                XCTAssertEqual(pixel(result, x: 233, y: y), pixel(source, x: 233, y: y))
            }
        }
    }
}
