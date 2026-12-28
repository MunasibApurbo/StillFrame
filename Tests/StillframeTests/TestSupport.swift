import AppKit
import XCTest
@testable import Stillframe

func fixture(_ width: Int = 80, _ height: Int = 60) -> CGImage {
    var bytes = [UInt8]()
    for y in 0..<height {
        let pixel: [UInt8] = y < height / 2 ? [255, 0, 0, 255] : [0, 0, 255, 255]
        for _ in 0..<width { bytes.append(contentsOf: pixel) }
    }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: .init(rawValue: CGImageAlphaInfo.last.rawValue),
                   provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
    let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!
    let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: 4))
}

extension XCTestCase {
    func makeIsolatedDefaults() -> UserDefaults {
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        return defaults
    }
}
