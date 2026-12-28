import AppKit
import Carbon.HIToolbox
import SwiftUI

struct ShortcutRecorder: View {
    let combo: KeyCombo?
    let allowSingleKey: Bool
    let actionTitle: String
    let onChange: (KeyCombo?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recording = false
    @State private var hovered = false
    @State private var monitor: Any?
    @State private var sessionID = UUID()

    private static let recordingStartedNotification = Notification.Name("StillframeShortcutRecordingStarted")

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if recording { stopRecording() } else { startRecording() }
            } label: {
                Group {
                    if recording {
                        Text("Press keys")
                            .foregroundStyle(.primary)
                    } else if let combo {
                        HStack(spacing: 3) {
                            ForEach(Array(combo.tokens.enumerated()), id: \.offset) { _, token in Text(token) }
                        }
                    } else {
                        Text("None")
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .padding(.horizontal, 10)
                .frame(minWidth: 96, minHeight: Hit.compact)
                .contentShape(Capsule())
            }
            .accessibilityLabel("Record \(actionTitle) shortcut")
            .accessibilityValue(recording ? "Press keys" : combo?.legend ?? "None")
            .buttonStyle(PressScaleButtonStyle())
            .background {
                if recording {
                    GlassSelectionIndicator(shape: Capsule(), prominent: true)
                } else {
                    Capsule().fill(Color.primary.opacity(hovered ? 0.10 : 0.045))
                }
            }
            .animation(reduceMotion ? nil : Motion.select, value: recording)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .onHover { hovered = $0 }

            if combo != nil {
                GlassCircleButton(symbol: "xmark", diameter: 22, iconSize: 9.5, foreground: .secondary) {
                    stopRecording()
                    onChange(nil)
                }
                .accessibilityLabel("Clear \(actionTitle) shortcut")
                .help("Clear shortcut")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Color.clear.frame(width: 22, height: 22).allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: combo != nil)
        .onChange(of: actionTitle) { _, _ in stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if recording { stopRecording() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.recordingStartedNotification)) { note in
            if recording, let activeID = note.object as? UUID, activeID != sessionID {
                stopRecording()
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        let nextID = UUID()
        sessionID = nextID
        NotificationCenter.default.post(name: Self.recordingStartedNotification, object: nextID)
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
            if flags == .command && event.keyCode == UInt16(kVK_Delete) {
                stopRecording()
                onChange(nil)
                return nil
            }
            guard let captured = KeyCombo.from(event: event),
                  (allowSingleKey || captured.hasModifier || captured.isFunctionKey),
                  !Self.isReservedSingleKey(captured) else {
                NSSound.beep()
                return nil
            }
            stopRecording()
            onChange(captured)
            return nil
        }
    }

    static func isReservedSingleKey(_ combo: KeyCombo) -> Bool {
        guard !combo.hasModifier else { return false }
        let code = Int(combo.keyCode)
        return code == kVK_Return || code == kVK_ANSI_KeypadEnter || code == kVK_Tab || code == kVK_Space
            || code == kVK_LeftArrow || code == kVK_RightArrow || code == kVK_UpArrow || code == kVK_DownArrow
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        recording = false
    }
}
