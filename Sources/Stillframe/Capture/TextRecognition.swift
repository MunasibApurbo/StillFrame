import CoreGraphics
import Vision

/// On-device Vision OCR, QR/barcode extraction, and sensitive-data bounding-box detection.
enum TextRecognition {
    struct Result: Sendable {
        let text: String
        let barcodes: [String]
        var preferredCopyString: String {
            let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedText.isEmpty {
                if barcodes.isEmpty { return trimmedText }
                let uniqueBarcodes = barcodes.filter { !trimmedText.contains($0) }
                return uniqueBarcodes.isEmpty ? trimmedText : trimmedText + "\n" + uniqueBarcodes.joined(separator: "\n")
            }
            return barcodes.joined(separator: "\n")
        }
    }

    private static let sensitivePatterns: [(regex: NSRegularExpression, captureGroup: Int)] = {
        let specs: [(String, Int)] = [
            // Email addresses
            (#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, 0),
            // Credit / payment card digit runs (13-19 digits with optional spaces or dashes)
            (#"\b(?:\d[ -]*?){13,19}\b"#, 0),
            // Common secret / API tokens
            (#"\b(?:sk-[A-Za-z0-9_-]{12,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-[0-9A-Za-z-]{10,}|(?:pk|sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}|(?:npm|pypi|hf)_[A-Za-z0-9]{16,})\b"#, 0),
            // JWTs and Bearer tokens
            (#"Bearer\s+[A-Za-z0-9._-]{16,}"#, 0),
            (#"\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+)?\b"#, 0),
            // Key-value secrets (redacts secret value)
            (#"(?:password|passwd|secret|api_?key|access_?token|auth_?token|private_?key)\s*[:=]\s*["']?([^\s"']{4,})["']?"#, 1),
            // IPv4 addresses
            (#"\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b"#, 0),
            // SSNs
            (#"\b\d{3}-\d{2}-\d{4}\b"#, 0),
            // Phone numbers with area code / separators
            (#"(?:\+?\d{1,3}[-.\s]?)?\(?\d{3}\)?[-.\s]\d{3}[-.\s]\d{4}\b"#, 0)
        ]
        return specs.compactMap { pattern, group in
            (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])).map { ($0, group) }
        }
    }()

    @concurrent static func recognize(_ image: CGImage) async throws -> Result {
        try autoreleasepool {
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = true
            textRequest.automaticallyDetectsLanguage = true
            textRequest.minimumTextHeight = 0

            let barcodeRequest = VNDetectBarcodesRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([textRequest, barcodeRequest])

            struct Segment {
                let text: String
                let minX: CGFloat
                let maxX: CGFloat
                let midY: CGFloat
                let height: CGFloat
            }

            struct Row {
                var segments: [Segment]
                var midYSum: CGFloat
                var maxHeight: CGFloat
            }

            let segments: [Segment] = (textRequest.results ?? []).compactMap { ob in
                guard let text = ob.topCandidates(1).first?.string, !text.isEmpty else { return nil }
                let box = ob.boundingBox
                return Segment(
                    text: text,
                    minX: box.minX,
                    maxX: box.maxX,
                    midY: 1 - box.midY,
                    height: max(0.001, box.height)
                )
            }
            .sorted { $0.midY < $1.midY }

            var rows: [Row] = []
            for seg in segments {
                if let rowIdx = rows.indices.reversed().first(where: { idx in
                    let row = rows[idx]
                    let rowMidY = row.midYSum / CGFloat(row.segments.count)
                    return abs(seg.midY - rowMidY) <= max(seg.height, row.maxHeight) * 0.52
                }) {
                    rows[rowIdx].segments.append(seg)
                    rows[rowIdx].midYSum += seg.midY
                    if seg.height > rows[rowIdx].maxHeight {
                        rows[rowIdx].maxHeight = seg.height
                    }
                } else {
                    rows.append(Row(segments: [seg], midYSum: seg.midY, maxHeight: seg.height))
                }
            }

            let lines: [String] = rows.map { row in
                let ordered = row.segments.sorted { $0.minX < $1.minX }
                var line = ordered[0].text
                for idx in 1..<ordered.count {
                    let prev = ordered[idx - 1]
                    let curr = ordered[idx]
                    let gap = curr.minX - prev.maxX
                    let threshold = max(prev.height, curr.height) * 2.4
                    line += (gap > threshold ? "\t" : " ") + curr.text
                }
                return line
            }

            var seenBarcodes = Set<String>()
            var barcodes: [String] = []
            for item in barcodeRequest.results ?? [] {
                if let payload = item.payloadStringValue, !payload.isEmpty, seenBarcodes.insert(payload).inserted {
                    barcodes.append(payload)
                }
            }
            return Result(text: lines.joined(separator: "\n"), barcodes: barcodes)
        }
    }

    /// Detects sensitive strings inside `image` (or `crop` in top-left source pixels) and returns source-pixel boxes.
    @concurrent static func sensitiveBoxes(in image: CGImage, within crop: CGRect? = nil) async throws -> [CGRect] {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let targetBox = (crop?.integral.intersection(bounds)) ?? bounds
        guard !targetBox.isNull, targetBox.width >= 4, targetBox.height >= 4 else { return [] }
        guard let targetImage = (targetBox == bounds ? image : image.cropping(to: targetBox)) else { return [] }

        return try autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.minimumTextHeight = 0
            let handler = VNImageRequestHandler(cgImage: targetImage, options: [:])
            try handler.perform([request])

            let width = CGFloat(targetImage.width)
            let height = CGFloat(targetImage.height)
            var boxes: [CGRect] = []

            for observation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first else { continue }
                let text = candidate.string
                guard text.utf8.count >= 6 else { continue }
                let nsRange = NSRange(location: 0, length: (text as NSString).length)
                for (pattern, group) in sensitivePatterns {
                    for match in pattern.matches(in: text, range: nsRange) {
                        let targetNSRange = (group > 0 && group < match.numberOfRanges && match.range(at: group).location != NSNotFound)
                            ? match.range(at: group)
                            : match.range
                        guard let range = Range(targetNSRange, in: text) else { continue }
                        let normalized: CGRect
                        if let exact = try? candidate.boundingBox(for: range)?.boundingBox {
                            normalized = exact
                        } else if targetNSRange.length >= max(4, (nsRange.length * 3) / 5) {
                            normalized = observation.boundingBox
                        } else {
                            continue
                        }
                        let rawRect = CGRect(
                            x: targetBox.minX + normalized.minX * width,
                            y: targetBox.minY + (1 - normalized.maxY) * height,
                            width: normalized.width * width,
                            height: normalized.height * height
                        )
                        let padX = max(4, rawRect.height * 0.18)
                        let padY = max(3, rawRect.height * 0.16)
                        let pixelRect = rawRect.insetBy(dx: -padX, dy: -padY).integral.intersection(targetBox)
                        if !pixelRect.isNull, pixelRect.width >= 4, pixelRect.height >= 4 {
                            let rectArea = pixelRect.width * pixelRect.height
                            let duplicate = boxes.contains { existing in
                                let overlap = existing.intersection(pixelRect)
                                guard !overlap.isNull else { return false }
                                let existingArea = existing.width * existing.height
                                return overlap.width * overlap.height >= min(rectArea, existingArea) * 0.7
                            }
                            if !duplicate {
                                boxes.append(pixelRect)
                            }
                        }
                    }
                }
            }
            return boxes
        }
    }
}
