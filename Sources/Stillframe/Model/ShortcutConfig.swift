import AppKit
import Carbon.HIToolbox

enum ShortcutGroup: String, CaseIterable, Identifiable {
    case global = "Global"
    case actions = "Actions"
    case tools = "Tools"
    var id: Self { self }
}

enum ShortcutAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case capture, recordScreen, captureArea, captureWindow, captureScreen, captureScroll, captureOCR, capturePrevious, openStudio
    case copy, save, saveAs, copyAndSave, pin, ocr, backdrop, autoRedact, stitch, share, link, search, webEdit, printImage, selectAll, undo, redo
    case toolSelect, toolPen, toolMarker, toolLine, toolArrow, toolRectangle, toolEllipse, toolText, toolCallout, toolCounter, toolSpotlight, toolRedact, toolBlur

    var id: Self { self }

    static let visibleGlobalCases: [ShortcutAction] = [
        .capture, .recordScreen, .captureScroll, .captureOCR, .capturePrevious, .openStudio
    ]

    static func visibleCases(for group: ShortcutGroup) -> [ShortcutAction] {
        switch group {
        case .global: return visibleGlobalCases
        case .actions, .tools: return allCases.filter { $0.group == group }
        }
    }

    var group: ShortcutGroup {
        switch self {
        case .capture, .recordScreen, .captureArea, .captureWindow, .captureScreen, .captureScroll, .captureOCR, .capturePrevious, .openStudio:
            return .global
        case .copy, .save, .saveAs, .copyAndSave, .pin, .ocr, .backdrop, .autoRedact, .stitch, .share, .link, .search, .webEdit, .printImage, .selectAll, .undo, .redo:
            return .actions
        case .toolSelect, .toolPen, .toolMarker, .toolLine, .toolArrow, .toolRectangle, .toolEllipse, .toolText, .toolCallout, .toolCounter, .toolSpotlight, .toolRedact, .toolBlur:
            return .tools
        }
    }

    var isGlobal: Bool { group == .global }

    var globalAction: GlobalHotKeyAction? {
        switch self {
        case .capture: return .capture
        case .recordScreen: return .recordScreen
        case .captureArea: return .captureArea
        case .captureWindow: return .captureWindow
        case .captureScreen: return .captureScreen
        case .captureScroll: return .captureScroll
        case .captureOCR: return .captureOCR
        case .capturePrevious: return .capturePrevious
        case .openStudio: return .openStudio
        default: return nil
        }
    }

    var markTool: MarkTool? {
        switch self {
        case .toolSelect: return .select
        case .toolPen: return .pen
        case .toolMarker: return .marker
        case .toolLine: return .line
        case .toolArrow: return .arrow
        case .toolRectangle: return .rectangle
        case .toolEllipse: return .ellipse
        case .toolText: return .text
        case .toolCallout: return .callout
        case .toolCounter: return .counter
        case .toolSpotlight: return .spotlight
        case .toolRedact: return .redact
        case .toolBlur: return .blur
        default: return nil
        }
    }

    var editorAction: EditorAction? {
        switch self {
        case .copy: return .copy
        case .save: return .save
        case .saveAs: return .saveAs
        case .copyAndSave: return .copyAndSave
        case .pin: return .pin
        case .ocr: return .ocr
        case .backdrop: return .backdrop
        case .autoRedact: return .autoRedact
        case .stitch: return .stitch
        case .share: return .share
        case .link: return .link
        case .search: return .search
        case .webEdit: return .webEdit
        case .printImage: return .printImage
        default: return nil
        }
    }

    static func from(tool: MarkTool) -> ShortcutAction {
        switch tool {
        case .select: return .toolSelect
        case .pen: return .toolPen
        case .marker: return .toolMarker
        case .line: return .toolLine
        case .arrow: return .toolArrow
        case .rectangle: return .toolRectangle
        case .ellipse: return .toolEllipse
        case .text: return .toolText
        case .callout: return .toolCallout
        case .counter: return .toolCounter
        case .spotlight: return .toolSpotlight
        case .redact: return .toolRedact
        case .blur: return .toolBlur
        }
    }

    var title: String {
        if let g = globalAction { return g.title }
        if let t = markTool { return t.title }
        switch self {
        case .copy: return "Copy"
        case .save: return "Save"
        case .saveAs: return "Save As"
        case .copyAndSave: return "Copy + Save"
        case .pin: return "Pin"
        case .ocr: return "OCR"
        case .backdrop: return "Background"
        case .autoRedact: return "Auto-Redact"
        case .stitch: return "Combine"
        case .share: return "Share"
        case .link: return "Link"
        case .search: return "Visual Search"
        case .webEdit: return "Photopea"
        case .printImage: return "Print"
        case .selectAll: return "Select All"
        case .undo: return "Undo"
        case .redo: return "Redo"
        default: return ""
        }
    }

    var symbol: String {
        if let g = globalAction { return g.symbol }
        if let t = markTool { return t.symbol }
        switch self {
        case .copy: return "doc.on.doc"
        case .save: return "arrow.down.to.line"
        case .saveAs: return "square.and.arrow.down"
        case .copyAndSave: return "doc.badge.arrow.up"
        case .pin: return "pin"
        case .ocr: return "text.viewfinder"
        case .backdrop: return "rectangle.inset.filled"
        case .autoRedact: return "eye.slash"
        case .stitch: return "rectangle.stack"
        case .share: return "square.and.arrow.up"
        case .link: return "link"
        case .search: return "sparkle.magnifyingglass"
        case .webEdit: return "wand.and.sparkles"
        case .printImage: return "printer"
        case .selectAll: return "selection.pin.in.out"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        default: return "command"
        }
    }

    var defaultCombo: KeyCombo? {
        switch self {
        case .capture: return KeyCombo.shiftCmd("9", keyCode: kVK_ANSI_9)
        case .recordScreen: return KeyCombo(keyCode: UInt16(kVK_ANSI_R), modifiers: [.control, .shift], key: "R")
        case .captureArea, .captureWindow, .captureScreen, .captureScroll, .captureOCR, .capturePrevious, .openStudio:
            return nil
        case .copy: return KeyCombo.cmd("c", keyCode: kVK_ANSI_C)
        case .save: return KeyCombo.cmd("s", keyCode: kVK_ANSI_S)
        case .saveAs: return KeyCombo.shiftCmd("s", keyCode: kVK_ANSI_S)
        case .copyAndSave, .stitch, .share: return nil
        case .pin: return KeyCombo.cmd("f", keyCode: kVK_ANSI_F)
        case .ocr: return KeyCombo.shiftCmd("t", keyCode: kVK_ANSI_T)
        case .backdrop: return KeyCombo.cmd("b", keyCode: kVK_ANSI_B)
        case .autoRedact: return KeyCombo.shiftCmd("b", keyCode: kVK_ANSI_B)
        case .link: return KeyCombo.cmd("d", keyCode: kVK_ANSI_D)
        case .search: return KeyCombo.shiftCmd("d", keyCode: kVK_ANSI_D)
        case .webEdit: return KeyCombo.cmd("e", keyCode: kVK_ANSI_E)
        case .printImage: return KeyCombo.cmd("p", keyCode: kVK_ANSI_P)
        case .selectAll: return KeyCombo.cmd("a", keyCode: kVK_ANSI_A)
        case .undo: return KeyCombo.cmd("z", keyCode: kVK_ANSI_Z)
        case .redo: return KeyCombo.shiftCmd("z", keyCode: kVK_ANSI_Z)
        case .toolSelect, .toolPen, .toolMarker, .toolLine, .toolArrow, .toolRectangle, .toolEllipse,
             .toolText, .toolCallout, .toolCounter, .toolSpotlight, .toolRedact, .toolBlur:
            let tool = markTool!
            return KeyCombo.single(tool.key, keyCode: Int(tool.defaultKeyCode))
        }
    }
}

struct ShortcutConfig: Codable, Equatable, Sendable {
    var bindings: [ShortcutAction: KeyCombo?]

    init(bindings: [ShortcutAction: KeyCombo?]) {
        self.bindings = bindings
    }

    init(from decoder: Decoder) throws {
        var map: [ShortcutAction: KeyCombo?] = [:]
        if var array = try? decoder.unkeyedContainer() {
            while !array.isAtEnd {
                let rawKey = try array.decode(String.self)
                let combo = try array.decode(KeyCombo?.self)
                if let action = ShortcutAction(rawValue: rawKey) {
                    map[action] = combo
                }
            }
        } else {
            let keyed = try decoder.container(keyedBy: AnyCodingKey.self)
            for key in keyed.allKeys {
                if let action = ShortcutAction(rawValue: key.stringValue) {
                    let combo = try keyed.decodeIfPresent(KeyCombo.self, forKey: key)
                    map[action] = combo
                }
            }
        }
        bindings = map
    }

    func encode(to encoder: Encoder) throws {
        var array = encoder.unkeyedContainer()
        for (action, combo) in bindings.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            try array.encode(action.rawValue)
            try array.encode(combo)
        }
    }

    private struct AnyCodingKey: CodingKey {
        let stringValue: String
        let intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue; self.intValue = nil }
        init?(intValue: Int) { self.stringValue = "\(intValue)"; self.intValue = intValue }
    }

    static var `default`: ShortcutConfig {
        var map: [ShortcutAction: KeyCombo?] = [:]
        for action in ShortcutAction.allCases {
            map[action] = action.defaultCombo
        }
        return ShortcutConfig(bindings: map)
    }

    func combo(for action: ShortcutAction) -> KeyCombo? {
        if let entry = bindings[action] { return entry }
        return action.defaultCombo
    }

    mutating func set(_ combo: KeyCombo?, for action: ShortcutAction) {
        if let combo {
            let candidates = action.isGlobal
                ? ShortcutAction.visibleGlobalCases
                : ShortcutAction.allCases.filter { !$0.isGlobal }
            for other in candidates where other != action {
                if self.combo(for: other) == combo {
                    bindings[other] = Optional<KeyCombo>.none
                }
            }
        }
        bindings[action] = combo
    }

    var globalCombos: [GlobalHotKeyAction: KeyCombo] {
        var map: [GlobalHotKeyAction: KeyCombo] = [:]
        for action in ShortcutAction.visibleGlobalCases {
            if let g = action.globalAction, let c = combo(for: action) {
                map[g] = c
            }
        }
        return map
    }

    func matchingEditorAction(for event: NSEvent) -> ShortcutAction? {
        for action in ShortcutAction.allCases where action.group == .actions {
            if let combo = combo(for: action), combo.matches(event) {
                return action
            }
        }
        return nil
    }

    func matchingTool(for event: NSEvent) -> MarkTool? {
        for action in ShortcutAction.allCases where action.group == .tools {
            if let combo = combo(for: action), combo.matches(event), let tool = action.markTool {
                return tool
            }
        }
        return nil
    }

    func tooltip(_ base: String, for action: ShortcutAction?) -> String {
        guard let action, let combo = combo(for: action) else { return base }
        return "\(base) (\(combo.legend))"
    }
}
