import AppKit
import CoreText

struct Annotation: Equatable, Sendable {
    let id: UUID
    let tool: MarkTool
    var points: [CGPoint]
    var controlPoint: CGPoint?
    var ink: Ink
    var width: CGFloat
    var text: String
    var filledStyle: Bool
    var counterNumber: Int
    var shape: RegionShape
    var strength: CGFloat?
    var softBackdrop: Bool
    var frostedStyle: Bool
    var tintedBorder: Bool
    var textMaxWidth: CGFloat?

    var fontSize: CGFloat { max(12, width * 5 + 7) }
    var calloutBaseFontSize: CGFloat { max(12, width * 3.8 + 6) }
    var counterRadius: CGFloat { max(11, width * 1.4 + 9) }

    init(
        id: UUID = UUID(),
        tool: MarkTool,
        points: [CGPoint],
        ink: Ink,
        width: CGFloat,
        text: String = "",
        controlPoint: CGPoint? = nil,
        filledStyle: Bool = false,
        counterNumber: Int = 1,
        shape: RegionShape = .roundedRect,
        strength: CGFloat? = nil,
        softBackdrop: Bool = true,
        frostedStyle: Bool = false,
        tintedBorder: Bool = false,
        textMaxWidth: CGFloat? = nil
    ) {
        self.id = id
        self.tool = tool
        self.points = points
        self.ink = ink
        self.width = width
        self.text = text
        self.controlPoint = controlPoint
        self.filledStyle = filledStyle
        self.counterNumber = counterNumber
        self.shape = shape
        self.strength = strength
        self.softBackdrop = softBackdrop
        self.frostedStyle = frostedStyle
        self.tintedBorder = tintedBorder
        self.textMaxWidth = textMaxWidth
    }

    mutating func offsetBy(dx: CGFloat, dy: CGFloat) {
        for i in points.indices {
            points[i].x += dx
            points[i].y += dy
        }
        if let cp = controlPoint {
            controlPoint = CGPoint(x: cp.x + dx, y: cp.y + dy)
        }
    }

    var boundingBox: CGRect {
        guard let first = points.first else { return .zero }
        switch tool {
        case .select: return .zero
        case .counter:
            let r = counterRadius
            return CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2)
        case .text:
            return textBoundingBox(at: first)
        case .callout:
            let box = calloutBox
            if let tip = controlPoint {
                return box.union(CGRect(origin: tip, size: .zero))
            }
            return box
        case .pen, .marker:
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points.dropFirst() {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            let pad = (tool == .marker ? width * 5 : width) / 2
            return CGRect(x: minX - pad, y: minY - pad, width: max(1, maxX - minX + pad * 2), height: max(1, maxY - minY + pad * 2))
        case .line, .arrow:
            let last = points.last ?? first
            var rect = CGRect(between: first, and: last)
            if let cp = controlPoint {
                rect = rect.union(CGRect(origin: cp, size: .zero))
            }
            return rect.insetBy(dx: -max(4, width), dy: -max(4, width))
        case .rectangle, .ellipse, .spotlight, .blur, .redact:
            let last = points.last ?? first
            return CGRect(between: first, and: last)
        }
    }

    var calloutBubbleBox: CGRect {
        guard let start = points.first else { return .zero }
        let end = points.last ?? start
        let raw = CGRect(between: start, and: end)
        return CGRect(
            x: raw.minX,
            y: raw.minY,
            width: max(96, raw.width),
            height: max(36, raw.height)
        )
    }

    var calloutBox: CGRect { calloutBubbleBox }

    func textMetrics(sample: String, color: NSColor) -> (font: NSFont, lines: [CTLine], width: CGFloat, lineHeight: CGFloat, totalHeight: CGFloat) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let lines = Self.wrappedCTLines(text: sample, font: font, color: color, maxWidth: textMaxWidth)
        let width = lines.reduce(CGFloat(20)) { best, line in
            max(best, ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))))
        }
        let lineHeight = ceil(font.ascender - font.descender + max(2, font.leading))
        let totalHeight = max(lineHeight, CGFloat(max(1, lines.count)) * lineHeight)
        return (font, lines, width, lineHeight, totalHeight)
    }

    func textBoundingBox(at origin: CGPoint) -> CGRect {
        let m = textMetrics(sample: text.isEmpty ? "Text" : text, color: .labelColor)
        let rect = CGRect(x: origin.x, y: origin.y, width: m.width, height: m.totalHeight)
        return filledStyle ? rect.insetBy(dx: -8, dy: -4) : rect
    }

    func hitTest(_ p: CGPoint, tolerance: CGFloat = 8) -> Bool {
        guard let start = points.first else { return false }
        switch tool {
        case .select: return false
        case .counter:
            return hypot(p.x - start.x, p.y - start.y) <= counterRadius + tolerance
        case .text:
            return textBoundingBox(at: start).insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .callout:
            return calloutBox.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .rectangle, .ellipse, .redact:
            return boundingBox.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .spotlight, .blur:
            let box = boundingBox
            if shape == .ellipse {
                let rx = max(1, box.width / 2 + tolerance)
                let ry = max(1, box.height / 2 + tolerance)
                let nx = (p.x - box.midX) / rx
                let ny = (p.y - box.midY) / ry
                return nx * nx + ny * ny <= 1
            }
            return box.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .line, .arrow:
            let end = points.last ?? start
            let pad = tolerance + width / 2
            if let cp = controlPoint {
                // Sample quadratic Bézier curve for hit testing
                var prev = start
                for step in 1...12 {
                    let t = CGFloat(step) / 12.0
                    let mt = 1 - t
                    let pt = CGPoint(
                        x: mt * mt * start.x + 2 * mt * t * cp.x + t * t * end.x,
                        y: mt * mt * start.y + 2 * mt * t * cp.y + t * t * end.y
                    )
                    if Self.distanceFromPoint(p, toSegment: prev, pt) <= pad { return true }
                    prev = pt
                }
                return false
            }
            return Self.distanceFromPoint(p, toSegment: start, end) <= pad
        case .pen, .marker:
            let pad = tolerance + (tool == .marker ? width * 2.5 : width / 2)
            let box = boundingBox.insetBy(dx: -pad, dy: -pad)
            guard box.contains(p) else { return false }
            if points.count == 1 {
                return hypot(p.x - start.x, p.y - start.y) <= pad
            }
            for i in 1..<points.count {
                if Self.distanceFromPoint(p, toSegment: points[i - 1], points[i]) <= pad {
                    return true
                }
            }
            return false
        }
    }

    func hitTestStroke(_ p: CGPoint, tolerance: CGFloat = 8) -> Bool {
        switch tool {
        case .rectangle:
            let box = boundingBox
            let outer = box.insetBy(dx: -(tolerance + width / 2), dy: -(tolerance + width / 2))
            let inner = box.insetBy(dx: tolerance + width / 2, dy: tolerance + width / 2)
            return outer.contains(p) && (inner.isNull || !inner.contains(p))
        case .ellipse:
            let box = boundingBox
            let rx = max(1, box.width / 2), ry = max(1, box.height / 2)
            let nx = (p.x - box.midX) / rx, ny = (p.y - box.midY) / ry
            let norm = hypot(nx, ny)
            let tol = (tolerance + width / 2) / max(1, min(rx, ry))
            return abs(norm - 1) <= tol
        case .spotlight:
            return false
        default:
            return hitTest(p, tolerance: tolerance)
        }
    }

    func handles() -> [(handle: AnnotationHandle, point: CGPoint)] {
        guard let start = points.first else { return [] }
        switch tool {
        case .line:
            let end = points.last ?? start
            return [(.point(0), start), (.point(1), end)]
        case .arrow:
            let end = points.last ?? start
            let mid: CGPoint
            if let cp = controlPoint {
                mid = CGPoint(
                    x: 0.25 * start.x + 0.5 * cp.x + 0.25 * end.x,
                    y: 0.25 * start.y + 0.5 * cp.y + 0.25 * end.y
                )
            } else {
                mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            }
            return [(.point(0), start), (.controlPoint, mid), (.point(1), end)]
        case .rectangle, .ellipse, .spotlight, .blur, .redact:
            let box = boundingBox
            return [Grip.topLeft, .topRight, .bottomRight, .bottomLeft].map { (.box($0), $0.point(in: box)) }
        case .callout:
            let box = calloutBox
            let tip = controlPoint ?? CGPoint(x: box.minX + 20, y: box.maxY + 14)
            var list = [Grip.topLeft, .topRight, .bottomRight, .bottomLeft].map { (AnnotationHandle.box($0), $0.point(in: box)) }
            list.append((.controlPoint, tip))
            return list
        case .counter, .text, .pen, .marker, .select:
            return []
        }
    }

    mutating func dragHandle(_ handle: AnnotationHandle, to point: CGPoint) {
        switch handle {
        case .point(let idx):
            if points.indices.contains(idx) {
                points[idx] = point
            }
        case .controlPoint:
            if tool == .arrow, let start = points.first, let end = points.last {
                controlPoint = CGPoint(
                    x: 2 * point.x - 0.5 * (start.x + end.x),
                    y: 2 * point.y - 0.5 * (start.y + end.y)
                )
            } else {
                controlPoint = point
            }
        case .box(let grip):
            guard let start = points.first, let end = points.last else { return }
            let box = tool == .callout ? calloutBox : CGRect(between: start, and: end)
            let resized = grip.resized(box, to: point)
            points = [resized.origin, CGPoint(x: resized.maxX, y: resized.maxY)]
        }
    }

    static func distanceFromPoint(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq <= 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    static func blurPercent(for strength: CGFloat) -> Int {
        let clamped = min(max(strength, 1), 24)
        return min(100, max(10, Int((15 + pow((clamped - 1) / 23.0, 0.72) * 85).rounded())))
    }

    static func spotlightDimAlpha(for strength: CGFloat) -> CGFloat {
        let clamped = min(max(strength, 1), 24)
        return 0.36 + pow((clamped - 1) / 23.0, 0.52) * 0.52
    }

    static func spotlightDimPercent(for strength: CGFloat) -> Int {
        Int((spotlightDimAlpha(for: strength) * 100).rounded())
    }

    static func regionPath(in box: CGRect, shape: RegionShape, cornerRadius: CGFloat) -> CGPath {
        switch shape {
        case .ellipse:
            return CGPath(ellipseIn: box, transform: nil)
        case .roundedRect:
            let cr = min(min(box.width, box.height) / 2, cornerRadius)
            return CGPath(roundedRect: box, cornerWidth: cr, cornerHeight: cr, transform: nil)
        }
    }
}
