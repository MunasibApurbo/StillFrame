import AppKit
import Carbon.HIToolbox

enum MarkTool: String, CaseIterable, Codable, Identifiable, Sendable {
    case select, pen, marker, line, arrow, rectangle, ellipse, text, callout, counter, spotlight, blur, redact
    var id: Self { self }

    var title: String {
        switch self {
        case .select: return "Move"
        case .pen: return "Pen"
        case .marker: return "Highlight"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .rectangle: return "Rect"
        case .ellipse: return "Ellipse"
        case .text: return "Text"
        case .callout: return "Callout"
        case .counter: return "Counter"
        case .spotlight: return "Spotlight"
        case .blur: return "Blur"
        case .redact: return "Pixelate"
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .pen: return "pencil.tip"
        case .marker: return "highlighter"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        case .callout: return "bubble.left"
        case .counter: return "1.circle"
        case .spotlight: return "viewfinder.circle"
        case .blur: return "aqi.medium"
        case .redact: return "checkerboard.rectangle"
        }
    }

    var key: String {
        switch self {
        case .select: return "v"
        case .pen: return "p"
        case .marker: return "h"
        case .line: return "l"
        case .arrow: return "a"
        case .rectangle: return "r"
        case .ellipse: return "o"
        case .text: return "t"
        case .callout: return "k"
        case .counter: return "n"
        case .spotlight: return "s"
        case .blur: return "u"
        case .redact: return "b"
        }
    }

    var defaultKeyCode: UInt16 {
        switch self {
        case .select: return UInt16(kVK_ANSI_V)
        case .pen: return UInt16(kVK_ANSI_P)
        case .marker: return UInt16(kVK_ANSI_H)
        case .line: return UInt16(kVK_ANSI_L)
        case .arrow: return UInt16(kVK_ANSI_A)
        case .rectangle: return UInt16(kVK_ANSI_R)
        case .ellipse: return UInt16(kVK_ANSI_O)
        case .text: return UInt16(kVK_ANSI_T)
        case .callout: return UInt16(kVK_ANSI_K)
        case .counter: return UInt16(kVK_ANSI_N)
        case .spotlight: return UInt16(kVK_ANSI_S)
        case .blur: return UInt16(kVK_ANSI_U)
        case .redact: return UInt16(kVK_ANSI_B)
        }
    }

    static var editableCases: [MarkTool] { allCases.filter { $0 != .select } }
}

struct Ink: Equatable, Sendable {
    let name: String
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat
    var color: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    var contrastingTextColor: NSColor {
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum > 0.58 ? .black : .white
    }

    static let palette: [Ink] = [
        .init(name: "Sky", r: 0.24, g: 0.64, b: 1),
        .init(name: "Coral", r: 1, g: 0.35, b: 0.32),
        .init(name: "Amber", r: 1, g: 0.76, b: 0.25),
        .init(name: "Lime", r: 0.56, g: 0.91, b: 0.44),
        .init(name: "Violet", r: 0.74, g: 0.58, b: 1),
        .init(name: "White", r: 1, g: 1, b: 1),
        .init(name: "Black", r: 0.05, g: 0.055, b: 0.06)
    ]
}


extension CGRect {
    init(between first: CGPoint, and last: CGPoint) {
        self.init(x: min(first.x, last.x), y: min(first.y, last.y),
                  width: abs(last.x - first.x), height: abs(last.y - first.y))
    }

    func clampedPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, minX), maxX), y: min(max(p.y, minY), maxY))
    }
}


enum RegionShape: String, CaseIterable, Codable, Identifiable, Sendable {
    case roundedRect, ellipse
    var id: Self { self }

    var title: String {
        switch self {
        case .roundedRect: return "Rounded Rectangle"
        case .ellipse: return "Oval"
        }
    }

    var shortTitle: String {
        switch self {
        case .roundedRect: return "Rounded"
        case .ellipse: return "Oval"
        }
    }
}

enum AnnotationHandle: Equatable {
    case point(Int)
    case controlPoint
    case box(Grip)
}


enum Grip: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return .init(x: rect.minX, y: rect.minY)
        case .top: return .init(x: rect.midX, y: rect.minY)
        case .topRight: return .init(x: rect.maxX, y: rect.minY)
        case .right: return .init(x: rect.maxX, y: rect.midY)
        case .bottomRight: return .init(x: rect.maxX, y: rect.maxY)
        case .bottom: return .init(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return .init(x: rect.minX, y: rect.maxY)
        case .left: return .init(x: rect.minX, y: rect.midY)
        }
    }
    func resized(_ box: CGRect, to p: CGPoint) -> CGRect {
        var a = box.origin
        var b = CGPoint(x: box.maxX, y: box.maxY)
        switch self {
        case .topLeft, .left, .bottomLeft: a.x = min(p.x, b.x - 1)
        case .topRight, .right, .bottomRight: b.x = max(p.x, a.x + 1)
        default: break
        }
        switch self {
        case .topLeft, .top, .topRight: a.y = min(p.y, b.y - 1)
        case .bottomLeft, .bottom, .bottomRight: b.y = max(p.y, a.y + 1)
        default: break
        }
        return CGRect(between: a, and: b)
    }
}

// Selection and annotation coordinates are always measured in source pixels, top left first.
