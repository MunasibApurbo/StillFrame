import AppKit
import Carbon.HIToolbox

struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    var keyCode: UInt16
    var modifiers: UInt
    var key: String

    static let modifierMask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], key: String? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.modifierMask).rawValue
        self.key = key ?? Self.label(for: keyCode) ?? "?"
    }

    var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers).intersection(Self.modifierMask)
    }

    var keyEquivalentCharacter: String? {
        if let mapped = Self.menuKeyEquivalents[Int(keyCode)] {
            return mapped
        }
        guard key.count == 1, let scalar = key.unicodeScalars.first, scalar.isASCII else {
            return nil
        }
        return key.lowercased()
    }

    var hasModifier: Bool { !modifierFlags.isEmpty }

    var isFunctionKey: Bool {
        Self.functionKeyCodes.contains(keyCode)
    }

    var tokens: [String] {
        var result: [String] = []
        let flags = modifierFlags
        if flags.contains(.control) { result.append("⌃") }
        if flags.contains(.option) { result.append("⌥") }
        if flags.contains(.shift) { result.append("⇧") }
        if flags.contains(.command) { result.append("⌘") }
        result.append(key)
        return result
    }

    var legend: String { tokens.joined() }

    var carbonModifiers: UInt32 {
        var mask: Int = 0
        let flags = modifierFlags
        if flags.contains(.command) { mask |= cmdKey }
        if flags.contains(.shift) { mask |= shiftKey }
        if flags.contains(.option) { mask |= optionKey }
        if flags.contains(.control) { mask |= controlKey }
        return UInt32(mask)
    }

    func matches(_ event: NSEvent) -> Bool {
        let eventMods = event.modifierFlags.intersection(Self.modifierMask)
        guard eventMods == modifierFlags else { return false }
        if event.keyCode == keyCode { return true }
        if let chars = event.charactersIgnoringModifiers?.uppercased(), !chars.isEmpty, chars == key.uppercased() {
            return true
        }
        return false
    }

    static func from(event: NSEvent) -> KeyCombo? {
        let code = event.keyCode
        // Reject bare Escape/Delete used for recorder control unless modified
        let flags = event.modifierFlags.intersection(modifierMask)
        if flags.isEmpty && (code == UInt16(kVK_Escape) || code == UInt16(kVK_Delete) || code == UInt16(kVK_ForwardDelete)) {
            return nil
        }
        let resolved = label(for: code) ?? event.charactersIgnoringModifiers?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let resolved, !resolved.isEmpty else { return nil }
        return KeyCombo(keyCode: code, modifiers: flags, key: resolved)
    }

    static func single(_ key: String, keyCode: Int) -> KeyCombo {
        KeyCombo(keyCode: UInt16(keyCode), modifiers: [], key: key.uppercased())
    }
    static func cmd(_ key: String, keyCode: Int) -> KeyCombo {
        KeyCombo(keyCode: UInt16(keyCode), modifiers: [.command], key: key.uppercased())
    }
    static func shiftCmd(_ key: String, keyCode: Int) -> KeyCombo {
        KeyCombo(keyCode: UInt16(keyCode), modifiers: [.command, .shift], key: key.uppercased())
    }

    private static let functionKeyCodes: Set<UInt16> = [
        UInt16(kVK_F1), UInt16(kVK_F2), UInt16(kVK_F3), UInt16(kVK_F4), UInt16(kVK_F5),
        UInt16(kVK_F6), UInt16(kVK_F7), UInt16(kVK_F8), UInt16(kVK_F9), UInt16(kVK_F10),
        UInt16(kVK_F11), UInt16(kVK_F12), UInt16(kVK_F13), UInt16(kVK_F14), UInt16(kVK_F15),
        UInt16(kVK_F16), UInt16(kVK_F17), UInt16(kVK_F18), UInt16(kVK_F19), UInt16(kVK_F20)
    ]

    static func label(for keyCode: UInt16) -> String? {
        keyLabels[Int(keyCode)]
    }

    private static let keyLabels: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",",
        kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "Esc", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
        kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]

    private static let menuKeyEquivalents: [Int: String] = [
        kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d", kVK_ANSI_E: "e",
        kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h", kVK_ANSI_I: "i", kVK_ANSI_J: "j",
        kVK_ANSI_K: "k", kVK_ANSI_L: "l", kVK_ANSI_M: "m", kVK_ANSI_N: "n", kVK_ANSI_O: "o",
        kVK_ANSI_P: "p", kVK_ANSI_Q: "q", kVK_ANSI_R: "r", kVK_ANSI_S: "s", kVK_ANSI_T: "t",
        kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x", kVK_ANSI_Y: "y",
        kVK_ANSI_Z: "z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Backslash: "\\", kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",",
        kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`",
        kVK_Space: " ", kVK_Return: "\r", kVK_Tab: "\t", kVK_Delete: "\u{8}",
        kVK_ForwardDelete: String(UnicodeScalar(NSDeleteFunctionKey)!),
        kVK_Escape: "\u{1B}",
        kVK_LeftArrow: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
        kVK_RightArrow: String(UnicodeScalar(NSRightArrowFunctionKey)!),
        kVK_UpArrow: String(UnicodeScalar(NSUpArrowFunctionKey)!),
        kVK_DownArrow: String(UnicodeScalar(NSDownArrowFunctionKey)!),
        kVK_F1: String(UnicodeScalar(NSF1FunctionKey)!), kVK_F2: String(UnicodeScalar(NSF2FunctionKey)!),
        kVK_F3: String(UnicodeScalar(NSF3FunctionKey)!), kVK_F4: String(UnicodeScalar(NSF4FunctionKey)!),
        kVK_F5: String(UnicodeScalar(NSF5FunctionKey)!), kVK_F6: String(UnicodeScalar(NSF6FunctionKey)!),
        kVK_F7: String(UnicodeScalar(NSF7FunctionKey)!), kVK_F8: String(UnicodeScalar(NSF8FunctionKey)!),
        kVK_F9: String(UnicodeScalar(NSF9FunctionKey)!), kVK_F10: String(UnicodeScalar(NSF10FunctionKey)!),
        kVK_F11: String(UnicodeScalar(NSF11FunctionKey)!), kVK_F12: String(UnicodeScalar(NSF12FunctionKey)!),
        kVK_F13: String(UnicodeScalar(NSF13FunctionKey)!), kVK_F14: String(UnicodeScalar(NSF14FunctionKey)!),
        kVK_F15: String(UnicodeScalar(NSF15FunctionKey)!), kVK_F16: String(UnicodeScalar(NSF16FunctionKey)!),
        kVK_F17: String(UnicodeScalar(NSF17FunctionKey)!), kVK_F18: String(UnicodeScalar(NSF18FunctionKey)!),
        kVK_F19: String(UnicodeScalar(NSF19FunctionKey)!), kVK_F20: String(UnicodeScalar(NSF20FunctionKey)!)
    ]
}

enum GlobalHotKeyAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case capture, recordScreen, captureArea, captureWindow, captureScreen, captureScroll, captureOCR, capturePrevious, openStudio
    var id: Self { self }

    var hotKeyID: UInt32 {
        switch self {
        case .capture: return 1
        case .captureArea: return 2
        case .captureWindow: return 3
        case .captureScreen: return 4
        case .openStudio: return 5
        case .captureScroll: return 6
        case .captureOCR: return 7
        case .capturePrevious: return 8
        case .recordScreen: return 9
        }
    }

    var title: String {
        switch self {
        case .capture: return "Capture"
        case .recordScreen: return "Record Screen"
        case .captureArea: return "Area"
        case .captureWindow: return "Window"
        case .captureScreen: return "Screen"
        case .captureScroll: return "Scrolling Capture"
        case .captureOCR: return "Recognize Text"
        case .capturePrevious: return "Previous Area"
        case .openStudio: return "Studio"
        }
    }

    var symbol: String {
        switch self {
        case .capture: return "viewfinder"
        case .recordScreen: return "record.circle"
        case .captureArea: return "rectangle.dashed"
        case .captureWindow: return "macwindow"
        case .captureScreen: return "display"
        case .captureScroll: return "arrow.up.and.down.text.horizontal"
        case .captureOCR: return "text.viewfinder"
        case .capturePrevious: return "arrow.counterclockwise.circle"
        case .openStudio: return "sparkles.rectangle.stack"
        }
    }

    static func from(id: UInt32) -> GlobalHotKeyAction? {
        allCases.first { $0.hotKeyID == id }
    }
}

@MainActor final class GlobalHotKey {
    private var registrations: [GlobalHotKeyAction: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    var onPress: ((GlobalHotKeyAction) -> Void)?
    private let signature: OSType = 0x53544652 // STFR

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
            guard let user, let event else { return OSStatus(eventNotHandledErr) }
            let object = Unmanaged<GlobalHotKey>.fromOpaque(user).takeUnretainedValue()
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == object.signature,
                  let action = GlobalHotKeyAction.from(id: id.id) else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { object.onPress?(action) }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    @discardableResult
    func register(_ action: GlobalHotKeyAction, combo: KeyCombo?) -> Bool {
        if let existing = registrations.removeValue(forKey: action) {
            UnregisterEventHotKey(existing)
        }
        guard let combo else { return true }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode),
            combo.carbonModifiers,
            EventHotKeyID(signature: signature, id: action.hotKeyID),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            registrations[action] = ref
            return true
        }
        return false
    }

    func sync(_ combos: [GlobalHotKeyAction: KeyCombo]) -> [GlobalHotKeyAction] {
        var failed: [GlobalHotKeyAction] = []
        for action in GlobalHotKeyAction.allCases {
            if !register(action, combo: combos[action]) {
                failed.append(action)
            }
        }
        return failed
    }

    isolated deinit {
        for ref in registrations.values { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// Scoped zero-permission Carbon Escape hotkey used strictly while a capture overlay,
/// countdown pill, or scrolling capture session is active so `Esc` always cancels
/// even if macOS has not transferred key focus to this LSUIElement process.
@MainActor final class EscapeHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var onEscape: (() -> Void)?
    private let signature: OSType = 0x53544553 // STES
    private let keyID: UInt32 = 1

    var isArmed: Bool { hotKeyRef != nil }

    func arm(_ action: @escaping () -> Void) {
        onEscape = action
        guard hotKeyRef == nil else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, user in
                guard let user, let event else { return OSStatus(eventNotHandledErr) }
                let box = Unmanaged<EscapeHotKey>.fromOpaque(user).takeUnretainedValue()
                var id = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &id
                )
                guard status == noErr, id.signature == box.signature, id.id == box.keyID else {
                    return OSStatus(eventNotHandledErr)
                }
                DispatchQueue.main.async { box.onEscape?() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            0,
            EventHotKeyID(signature: signature, id: keyID),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            hotKeyRef = ref
        }
    }

    func disarm() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        onEscape = nil
    }

    isolated deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handler { RemoveEventHandler(handler) }
    }
}
