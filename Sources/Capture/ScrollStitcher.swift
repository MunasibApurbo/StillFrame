import CoreGraphics
import Foundation

/// Incrementally stitches sequential vertically scrolled frames by detecting row overlap.
final class ScrollStitcher {
    private struct FrameStrip {
        let sourceHeight: Int
        let width: Int
        let height: Int
        let luma: [UInt8]
        let rowVariance: [Double]
    }

    private static let maxStitchedHeight = 18_000
    private static let graySpace = CGColorSpaceCreateDeviceGray()
    private var slices: [CGImage] = []
    private var previous: FrameStrip?
    private(set) var totalHeight: Int = 0
    var frameCount: Int { slices.count }

    func append(_ image: CGImage) -> Bool {
        if let first = slices.first, image.width != first.width || image.height != first.height { return false }
        let strip = Self.makeStrip(from: image)
        guard let prev = previous else {
            slices = [image]
            previous = strip
            totalHeight = image.height
            return true
        }
        guard Self.meanAbsDifference(prev.luma, strip.luma) >= 1.2 else { return false }

        guard let overlap = Self.findVerticalOverlap(previous: prev, current: strip) else {
            return false
        }
        let newSliceHeight = image.height - overlap
        guard newSliceHeight >= 4, totalHeight + newSliceHeight <= Self.maxStitchedHeight else {
            return false
        }

        // CGImage crops can retain their entire parent. Copy just the new rows
        // into the final output format so old screen buffers can be released.
        let rect = CGRect(x: 0, y: overlap, width: image.width, height: newSliceHeight)
        guard let crop = image.cropping(to: rect),
              let context = CGContext(data: nil, width: image.width, height: newSliceHeight,
                  bitsPerComponent: 8, bytesPerRow: 0, space: ImageFile.rgbColorSpace(for: slices[0]),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.setBlendMode(.copy)
        context.draw(crop, in: CGRect(origin: .zero, size: rect.size))
        guard let slice = context.makeImage() else { return false }
        slices.append(slice)
        previous = strip
        totalHeight += newSliceHeight
        return true
    }

    func finish() -> CGImage? {
        guard let first = slices.first else { return nil }
        if slices.count == 1 { return first }
        let width = first.width
        let height = totalHeight
        let space = ImageFile.rgbColorSpace(for: first)
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return first }

        var bottom = height
        ctx.setBlendMode(.copy)
        for slice in slices {
            bottom -= slice.height
            ctx.draw(slice, in: CGRect(x: 0, y: bottom, width: width, height: slice.height))
        }
        return ctx.makeImage() ?? first
    }

    private static func makeStrip(from image: CGImage) -> FrameStrip {
        // Sample the central 70% horizontally to ignore scrollbars and edge chrome.
        let stripW = min(220, max(24, Int(Double(image.width) * 0.7)))
        let stripH = min(600, max(32, image.height))
        var luma = [UInt8](repeating: 0, count: stripW * stripH)
        if let ctx = CGContext(
            data: &luma,
            width: stripW,
            height: stripH,
            bitsPerComponent: 8,
            bytesPerRow: stripW,
            space: graySpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) {
            ctx.interpolationQuality = .low
            let srcRect = CGRect(
                x: Double(image.width) * 0.15,
                y: 0,
                width: Double(image.width) * 0.7,
                height: Double(image.height)
            )
            if let cropped = image.cropping(to: srcRect) {
                ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: stripW, height: stripH))
            }
        }

        var variances = [Double](repeating: 0, count: stripH)
        luma.withUnsafeBufferPointer { lumaPtr in
            let invW = 1.0 / Double(stripW)
            for row in 0..<stripH {
                let base = row * stripW
                var sum = 0
                var sumSq = 0
                for x in 0..<stripW {
                    let v = Int(lumaPtr[base + x])
                    sum += v
                    sumSq += v * v
                }
                let mean = Double(sum) * invW
                variances[row] = max(0, Double(sumSq) * invW - mean * mean)
            }
        }
        return FrameStrip(sourceHeight: image.height, width: stripW, height: stripH, luma: luma, rowVariance: variances)
    }

    private static func meanAbsDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        return a.withUnsafeBufferPointer { ap in
            b.withUnsafeBufferPointer { bp in
                var total = 0
                var count = 0
                var i = 0
                while i < ap.count {
                    total += abs(Int(ap[i]) - Int(bp[i]))
                    count += 1
                    i += 4
                }
                return Double(total) / Double(max(1, count))
            }
        }
    }

    /// Finds how many source pixels from the top of `current` overlap the bottom of `previous`.
    private static func findVerticalOverlap(previous: FrameStrip, current: FrameStrip) -> Int? {
        let stripH = previous.height
        let stripW = previous.width
        let minOverlap = max(8, stripH / 10)
        let maxOverlap = stripH - 4
        guard minOverlap < maxOverlap else { return nil }

        let bestOverlap: Int? = previous.luma.withUnsafeBufferPointer { pLuma in
            current.luma.withUnsafeBufferPointer { cLuma in
                previous.rowVariance.withUnsafeBufferPointer { pVar in
                    current.rowVariance.withUnsafeBufferPointer { cVar in
                        var topIgnore = 0
                        let maxHeader = Int(Double(stripH) * 0.20)
                        let invW = 1.0 / Double(stripW)
                        while topIgnore < maxHeader {
                            let base = topIgnore * stripW
                            var diff = 0
                            for x in 0..<stripW {
                                diff += abs(Int(pLuma[base + x]) - Int(cLuma[base + x]))
                            }
                            if Double(diff) * invW < 1.2 { topIgnore += 1 } else { break }
                        }

                        var bestMatch: Int?
                        var bestScore = Double.greatestFiniteMagnitude
                        var bestInformativeRows = 0
                        let minEffectiveRows = max(6, minOverlap / 2)
                        let invSampleW = 1.0 / Double(max(1, (stripW + 1) / 2))

                        candidates: for overlap in stride(from: maxOverlap, through: minOverlap, by: -1) {
                            let prevStart = stripH - overlap
                            let effectiveRows = overlap - topIgnore
                            guard effectiveRows >= minEffectiveRows else { continue }

                            let errorLimit = (bestScore + 0.35) * Double((effectiveRows + 1) / 2)
                            var errorSum = 0.0
                            var informative = 0
                            var rowsChecked = 0
                            var r = 0
                            while r < effectiveRows {
                                let pRow = prevStart + topIgnore + r
                                let cRow = topIgnore + r
                                guard pRow < stripH, cRow < stripH else { break }
                                if pVar[pRow] > 6 || cVar[cRow] > 6 {
                                    informative += 1
                                }
                                let pBase = pRow * stripW
                                let cBase = cRow * stripW
                                var rowDiff = 0
                                var x = 0
                                while x < stripW {
                                    rowDiff += abs(Int(pLuma[pBase + x]) - Int(cLuma[cBase + x]))
                                    x += 2
                                }
                                errorSum += Double(rowDiff) * invSampleW
                                if errorSum > errorLimit { continue candidates }
                                rowsChecked += 1
                                r += 2
                            }
                            guard rowsChecked > 0 else { continue }
                            let meanError = errorSum / Double(rowsChecked)
                            if meanError < bestScore || (abs(meanError - bestScore) < 0.35 && informative > bestInformativeRows) {
                                bestScore = meanError
                                bestMatch = overlap
                                bestInformativeRows = informative
                            }
                        }

                        guard bestScore < 8.5, bestInformativeRows >= 2 else { return nil }
                        return bestMatch
                    }
                }
            }
        }

        guard let bestOverlap else { return nil }
        let ratio = Double(bestOverlap) / Double(stripH)
        let sourceOverlap = Int((ratio * Double(previous.sourceHeight)).rounded())
        return max(4, min(previous.sourceHeight - 4, sourceOverlap))
    }
}
