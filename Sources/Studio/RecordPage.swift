import AppKit
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// Minimal screen recording launcher matching Studio's Liquid Glass & Solid suite aesthetic.
struct RecordPage: View {
    @ObservedObject var state: StudioState
    @ObservedObject var recorder: ScreenRecorderEngine
    let app: AppController

    @State private var displays: [SCDisplay] = []
    @State private var windows: [SCWindow] = []
    @State private var selectedDisplayID: CGDirectDisplayID?
    @State private var selectedWindowID: CGWindowID?
    @State private var openTick = 0
    @State private var targetHovered = false
    @State private var targetTick = 0
    @State private var recordTick = 0
    @State private var dotPulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Space.l) {
            CaptureStage(tool: MenuBarCaptureItem(rawValue: state.recording.sourceKind.rawValue) ?? .display, recording: true) {
                Menu {
                    Button {
                        selectArea()
                    } label: {
                        if state.recording.sourceKind == .area {
                            Label("Select Area", systemImage: "checkmark")
                        } else {
                            Label("Select Area", systemImage: "viewfinder")
                        }
                    }
                    Divider()
                    Section("Displays") {
                        if displays.isEmpty {
                            Text("No Displays")
                        } else {
                            ForEach(Array(displays.enumerated()), id: \.element.displayID) { idx, d in
                                Button {
                                    state.recording.sourceKind = .display
                                    selectedDisplayID = d.displayID
                                    if !reduceMotion { targetTick += 1 }
                                } label: {
                                    let label = "Display \(idx + 1) (\(d.width)×\(d.height))"
                                    if state.recording.sourceKind == .display && activeDisplayID == d.displayID {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        }
                    }
                    Section("Windows") {
                        if windows.isEmpty {
                            Text("No Windows")
                        } else {
                            ForEach(windows, id: \.windowID) { w in
                                Button {
                                    state.recording.sourceKind = .window
                                    selectedWindowID = w.windowID
                                    if !reduceMotion { targetTick += 1 }
                                } label: {
                                    let label = windowTitle(w)
                                    if state.recording.sourceKind == .window && activeWindowID == w.windowID {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    Button {
                        Task { await refreshSources() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                } label: {
                    targetPillLabel
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .background {
                    Color.clear.nestedSurface(Capsule(), role: .control, hovering: targetHovered)
                        .allowsHitTesting(false)
                }
                .onHover { targetHovered = $0 }
                .help("Hover to pick a window, drag an area, or click desktop")
                .accessibilityLabel("Recording target")
                .accessibilityValue(targetSummary)
            }
            .disabled(recorder.isRecording)
            HStack(spacing: Space.s) {
                if recorder.isRecording {
                    HStack(spacing: Space.s) {
                        Circle()
                            .fill(recorder.isPaused ? Color.orange : Color.red)
                            .frame(width: 8.5, height: 8.5)
                            .opacity(!recorder.isPaused && dotPulse ? 0.45 : 1.0)
                            .animation(
                                recorder.isPaused || reduceMotion
                                    ? .default
                                    : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                                value: dotPulse
                            )
                        Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2))))
                            .font(.studioBody.weight(.semibold).monospacedDigit())
                    }
                    .onAppear { dotPulse = !recorder.isPaused && !reduceMotion }
                    .onChange(of: recorder.isPaused) { _, paused in dotPulse = !paused && !reduceMotion }
                    Spacer()
                    Button(recorder.isPaused ? "Resume" : "Pause") { recorder.togglePause() }
                        .buttonStyle(.glassCapsule)
                    if recorder.hasActiveMic {
                        GlassCircleButton(
                            symbol: recorder.micMuted ? "mic.slash" : "mic",
                            diameter: Hit.regular,
                            iconSize: 14,
                            foreground: recorder.micMuted ? .secondary : .primary
                        ) {
                            recorder.toggleMicMute()
                        }
                        .help(recorder.micMuted ? "Unmute Microphone" : "Mute Microphone")
                        .accessibilityLabel(recorder.micMuted ? "Unmute Microphone" : "Mute Microphone")
                    }
                    GlassCircleButton(symbol: "plus.magnifyingglass", diameter: Hit.regular, iconSize: 14) {
                        recorder.dropZoomMarker()
                    }
                    .help("Add Zoom Marker (⌘⌥Z)")
                    .accessibilityLabel("Add Zoom Marker")
                    GlassCircleButton(symbol: "trash", diameter: Hit.regular, iconSize: 14, foreground: .secondary) {
                        Task { await recorder.cancel() }
                    }
                    .help("Discard Recording")
                    .accessibilityLabel("Discard Recording")
                } else {
                    Button {
                        if !reduceMotion { openTick += 1 }
                        app.openVideo()
                    } label: {
                        HoverLabel(
                            title: "Open Video",
                            systemImage: "folder",
                            size: 13,
                            weight: .medium,
                            trigger: openTick
                        )
                    }
                    .buttonStyle(.glassCapsule)
                    Spacer()
                    HStack(spacing: Space.xs) {
                        RecordInputToggle(name: "System audio", onSymbol: "speaker.wave.2", offSymbol: "speaker.slash", isOn: $state.recording.capturesSystemAudio)
                        RecordInputToggle(name: "Microphone", onSymbol: "mic", offSymbol: "mic.slash", isOn: $state.recording.capturesMic)
                        RecordInputToggle(name: "Webcam", onSymbol: "video", offSymbol: "video.slash", isOn: $state.recording.capturesWebcam)
                    }
                    Divider().frame(height: 18)
                    StudioOption(symbol: "timer", title: state.recording.countdownSeconds == 0 ? "Timer" : "\(state.recording.countdownSeconds)s") {
                        Picker("Countdown", selection: $state.recording.countdownSeconds) {
                            ForEach([0, 3, 5], id: \.self) { Text($0 == 0 ? "Off" : "\($0)s").tag($0) }
                        }.pickerStyle(.inline)
                    }
                    StudioOption(symbol: "film", title: "\(state.recording.fps) fps") {
                        Picker("Frame rate", selection: $state.recording.fps) {
                            ForEach([30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                        }.pickerStyle(.inline)
                    }
                }
                Button {
                    if !reduceMotion { recordTick += 1 }
                    if recorder.isRecording { Task { await recorder.stop() } }
                    else { startRecording() }
                } label: {
                    HStack(spacing: Space.s) {
                        HoverSymbol(
                            systemName: recorder.isRecording ? "stop.fill" : "circle.fill",
                            size: 11,
                            weight: .semibold,
                            active: recorder.isRecording,
                            hoverTick: recordTick
                        )
                        .foregroundStyle(.red)
                        Text(recorder.isRecording ? "Stop" : "Record")
                    }.frame(minWidth: 86, minHeight: 34)
                }
                .buttonStyle(.glassCapsule(.prominent))
                .disabled(!recorder.isRecording && state.hasAccess && missingSource)
                .keyboardShortcut(.defaultAction)
            }.font(.studioBody.weight(.medium))
        }
        .padding(.horizontal, Space.edge)
        .padding(.top, Space.xs)
        .padding(.bottom, Space.l)
        .task(id: state.hasAccess) { if state.hasAccess { await refreshSources() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if state.hasAccess && !recorder.isRecording { Task { await refreshSources() } }
        }
    }

    private func selectArea() {
        state.recording.sourceKind = .area
        if !reduceMotion { targetTick += 1 }
    }

    private var activeDisplayID: CGDirectDisplayID? {
        displays.contains(where: { $0.displayID == selectedDisplayID }) ? selectedDisplayID : displays.first?.displayID
    }

    private var activeWindowID: CGWindowID? {
        windows.contains(where: { $0.windowID == selectedWindowID }) ? selectedWindowID : windows.first?.windowID
    }

    private var missingSource: Bool {
        switch state.recording.sourceKind {
        case .display: displays.isEmpty
        case .window: windows.isEmpty
        case .area: false
        }
    }

    private var targetPillLabel: some View {
        HStack(spacing: 6) {
            HoverSymbol(
                systemName: state.recording.sourceKind.symbol,
                size: 13,
                weight: .medium,
                hoverTick: targetTick
            )
            .foregroundStyle(targetHovered ? Color.primary : GlassInk.secondary)
            Text(targetSummary)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(GlassInk.secondary)
        }
        .padding(.horizontal, 12)
        .frame(width: 152, height: Hit.regular)
        .contentShape(Capsule())
    }

    private var targetSummary: String {
        switch state.recording.sourceKind {
        case .area:
            return "Auto · Area"
        case .display:
            if let idx = displays.firstIndex(where: { $0.displayID == activeDisplayID }) {
                return "Display \(idx + 1)"
            }
            return displays.isEmpty ? "No Displays" : "Display 1"
        case .window:
            if let w = windows.first(where: { $0.windowID == activeWindowID }) {
                return windowTitle(w)
            }
            return windows.isEmpty ? "No Windows" : "Window"
        }
    }

    private func windowTitle(_ w: SCWindow) -> String {
        let appName = w.owningApplication?.applicationName ?? "App"
        let title = (w.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? appName : "\(appName) — \(title)"
    }

    private func refreshSources() async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return }
        guard !Task.isCancelled else { return }
        let myPID = ProcessInfo.processInfo.processIdentifier
        displays = content.displays
        windows = content.windows.filter {
            $0.isOnScreen
            && $0.owningApplication?.processID != myPID
            && $0.frame.width > 180
            && $0.frame.height > 120
            && !($0.owningApplication?.bundleIdentifier ?? "").hasPrefix("com.apple.controlcenter")
        }
        if !displays.contains(where: { $0.displayID == selectedDisplayID }) { selectedDisplayID = displays.first?.displayID }
        if !windows.contains(where: { $0.windowID == selectedWindowID }) { selectedWindowID = windows.first?.windowID }
    }

    private func startRecording() {
        let display = displays.first { $0.displayID == selectedDisplayID } ?? displays.first
        let win = windows.first { $0.windowID == selectedWindowID } ?? windows.first
        app.startRecording(config: state.recording, display: display, window: win)
    }
}

private struct RecordInputToggle: View {
    let name: String
    let onSymbol: String
    let offSymbol: String
    @Binding var isOn: Bool
    @State private var hovered = false
    @State private var clickTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.insideGlassPanel) private var insidePanel

    var body: some View {
        Button {
            if !reduceMotion { clickTick += 1 }
            isOn.toggle()
        } label: {
            HoverSymbol(
                systemName: isOn ? onSymbol : offSymbol,
                size: 14,
                weight: .medium,
                active: isOn,
                hoverTick: clickTick
            )
            .foregroundStyle(isOn || hovered ? Color.primary : GlassInk.secondary)
            .frame(width: Hit.regular, height: Hit.regular)
            .background {
                if isOn {
                    GlassSelectionIndicator(shape: Circle())
                } else if insidePanel {
                    Color.clear.nestedSurface(Circle(), role: .control, hovering: hovered)
                        .allowsHitTesting(false)
                } else {
                    Color.clear.glassSurface(Circle(), interactive: true, elevation: .low)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovered = $0 }
        .help(name + (isOn ? " On" : " Off"))
        .accessibilityLabel(name)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}
