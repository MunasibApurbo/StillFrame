import AppKit
import AVFoundation
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case permissions = "Permissions"
    case appearance = "Appearance"
    case capture = "Capture"
    case recording = "Recording"
    case editor = "Editor"
    case export = "Export"
    case shortcuts = "Shortcuts"

    var id: Self { self }
}

private struct HistoryLimitOption: Hashable, Identifiable {
    let count: Int
    var id: Int { count }
    static let options = [10, 30, 50, 100].map(HistoryLimitOption.init)
}

struct SettingsPage: View {
    @ObservedObject var state: StudioState
    let app: AppController

    @AppStorage(GlassKeys.style) private var glassStyle: GlassPreference = .glass
    @AppStorage(GlassKeys.appearance) private var appearancePref: AppearancePreference = .system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @State private var camAllowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    @State private var axAllowed = AXIsProcessTrusted()

    static let size = CGSize(width: 580, height: 520)

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.1"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                destination(.general, "gearshape")
                destination(.appearance, "paintpalette")
                destination(.permissions, "hand.raised")
                Divider().padding(.vertical, Space.s).padding(.horizontal, Space.s)
                destination(.capture, "viewfinder")
                destination(.recording, "record.circle")
                destination(.export, "square.and.arrow.up")
                destination(.shortcuts, "keyboard")
                Text("Editor")
                    .font(.studioMeta.weight(.semibold))
                    .foregroundStyle(GlassInk.secondary)
                    .padding(.leading, Space.s)
                    .padding(.top, Space.l)
                    .padding(.bottom, Space.xs)
                    .accessibilityAddTraits(.isHeader)
                destination(.editor, "rectangle.bottomthird.inset.filled", group: .actionStrip)
                destination(.editor, "pencil.tip", group: .markupTools)
                destination(.editor, "circle.dashed", group: .toolEffects)
            }
            .padding(.horizontal, Space.s)
            .frame(width: 164)

            Divider().opacity(0.6)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    switch state.settingsPane {
                    case .general: general
                    case .appearance: appearance
                    case .permissions: permissions
                    case .capture: capture
                    case .recording: recording
                    case .editor: EditorPreferencesView(state: state)
                    case .export: export
                    case .shortcuts: shortcuts
                    }
                    if state.settingsPane != .permissions {
                        resetButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.xl)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xl)
            }
            .scrollBounceBehavior(.basedOnSize)
            .overlayScrollThumb(top: 8, bottom: 8, trailing: 4)
            .id(state.settingsPane == .editor ? state.editorGroup.rawValue : state.settingsPane.rawValue)
        }
        .padding(.bottom, Space.l)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func destination(_ pane: SettingsPane, _ symbol: String, group: EditorSettingsGroup? = nil) -> some View {
        let selected = state.settingsPane == pane && (group == nil || group == state.editorGroup)
        return SettingsDestinationButton(
            title: group?.rawValue ?? pane.rawValue,
            symbol: symbol,
            selected: selected
        ) {
            if let group { state.editorGroup = group }
            state.settingsPane = pane
        }
    }

    private var resetButton: some View {
        Button {
            app.confirmDestructive(resetTitle + "?", detail: resetAlertDetail, button: resetConfirmButton) {
                reset()
            }
        } label: {
            Text(state.settingsPane == .general ? "Reset All Settings" : "Reset \(state.settingsPane.rawValue)")
        }
        .buttonStyle(.glassCapsule(.destructive, size: .small))
        .accessibilityLabel(resetTitle)
    }

    private var resetConfirmButton: String {
        state.settingsPane == .general ? "Reset All" : "Reset"
    }

    private var resetAlertDetail: String {
        switch state.settingsPane {
        case .general, .permissions: "Resets all settings to defaults."
        case .appearance: "Resets theme and glass style."
        case .capture: "Resets capture mode, guides, and Quick Access."
        case .recording: "Resets recording options, format, and resolution."
        case .editor: "Resets toolbar items, Spotlight, and Blur."
        case .export: "Resets format, folder, naming, and sharing."
        case .shortcuts: "Resets all hotkeys to defaults."
        }
    }

    private var resetTitle: String {
        switch state.settingsPane {
        case .general, .permissions: "Reset all preferences"
        case .appearance: "Reset appearance settings"
        case .capture: "Reset capture settings"
        case .recording: "Reset recording settings"
        case .editor: "Reset editor settings"
        case .export: "Reset export settings"
        case .shortcuts: "Reset shortcuts"
        }
    }

    private func reset() {
        switch state.settingsPane {
        case .general, .permissions:
            state.resetAllPreferences()
            glassStyle = .glass
            appearancePref = .system
            broadcastGlassChange()
            app.syncHotKeys()
            app.applyActivationPolicy()
            app.notice("Preferences reset")
        case .appearance:
            glassStyle = .glass
            appearancePref = .system
            broadcastGlassChange()
            app.notice("Appearance restored")
        case .capture:
            state.resetCapture()
            app.notice("Capture defaults restored")
        case .recording:
            state.resetRecording()
            app.notice("Recording defaults restored")
        case .editor:
            state.resetEditor()
            app.notice("Editor defaults restored")
        case .export:
            state.resetExport()
            app.notice("Export defaults restored")
        case .shortcuts:
            state.resetShortcuts()
            app.syncHotKeys()
            app.notice("Shortcuts reset")
        }
    }

    private func broadcastGlassChange(appearance: AppearancePreference? = nil) {
        app.applyAppearanceToWindows(preference: appearance)
        SuiteAppearanceSync.publish(appearance: appearance, glassStyle: glassStyle, fallbackBundleID: "com.stillframe.capture")
        NotificationCenter.default.post(name: GlassKeys.didChangeNotification, object: nil)
    }

    private var appearance: some View {
        Group {
            GroupedSection(title: "Theme") {
                GroupedRow(label: "Appearance") {
                    GlassSegmented(
                        selection: $appearancePref,
                        options: AppearancePreference.allCases.map { ($0, $0 == .system ? "System" : $0.title) },
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Appearance")
                }

                GroupedRow(label: "Window style") {
                    GlassSegmented(
                        selection: $glassStyle,
                        options: GlassPreference.allCases.map { ($0, $0.title) },
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Window style")
                }
            }
        }
        .onChange(of: appearancePref) { _, next in broadcastGlassChange(appearance: next) }
        .onChange(of: glassStyle) { _, _ in broadcastGlassChange() }
    }

    private var general: some View {
        Group {
            GroupedSection(title: "Startup & Menu Bar") {
                SettingSwitchRow(
                    title: "Launch at login",
                    isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { state.setLaunchAtLogin($0) }
                    )
                )
                .disabled(!StudioState.canManageLoginItem)
                SettingSwitchRow(
                    title: "Show in Dock",
                    isOn: Binding(
                        get: { !state.functions.menuBarOnly },
                        set: { state.functions.menuBarOnly = !$0; app.applyActivationPolicy() }
                    )
                )
                GroupedRow(label: "Menu bar click") {
                    PillMenuButton(options: MenuBarClickAction.allCases, selection: $state.functions.menuBarClick, label: \.title)
                        .accessibilityLabel("Menu bar click")
                        .accessibilityValue(state.functions.menuBarClick.title)
                }
                GroupedRow(label: "Menu bar right-click") {
                    PillMenuButton(options: MenuBarRightClickAction.allCases, selection: $state.functions.menuBarRightClick, label: \.title)
                        .accessibilityLabel("Menu bar right-click")
                        .accessibilityValue(state.functions.menuBarRightClick.title)
                }
            }
            GroupedSection(title: "Menu Bar Items") {
                ForEach(MenuBarCaptureItem.visibleCases) { item in
                    GroupedRow(label: item.fullTitle, symbol: item.symbol) {
                        Toggle(item.fullTitle, isOn: Binding(
                            get: { state.functions.menuBarCaptureItems.contains(item) },
                            set: { _ in state.functions.toggleMenuBarCaptureItem(item) }
                        ))
                        .labelsHidden()
                        .toggleStyle(AccentSwitchStyle())
                        .disabled(state.functions.menuBarCaptureItems == [item])
                    }
                }
                HStack {
                    Button("Restore Defaults") { state.resetMenuBar() }
                        .buttonStyle(.glassCapsule(size: .small))
                    Spacer()
                }
                .padding(.top, Space.xs)
            }
            GroupedSection(title: "Library") {
                GroupedRow(label: "History limit") {
                    SettingsSegment(
                        options: HistoryLimitOption.options,
                        selection: Binding(
                            get: {
                                let cur = state.functions.historyLimit
                                let nearest = HistoryLimitOption.options.min { abs($0.count - cur) < abs($1.count - cur) }
                                return nearest ?? HistoryLimitOption(count: 30)
                            },
                            set: { state.functions.historyLimit = $0.count }
                        ),
                        title: { "\($0.count)" }
                    )
                }
                .help("Maximum saved items kept in the Library and Menu Bar")
            }
            GroupedSection(title: "About") {
                GroupedRow(label: "Still Frame") {
                    SuiteSupportMenu(app: "Still Frame", privacy: "Captures are saved to your chosen folder. Recording can include system audio, microphone and camera. Temporary links upload to Litterbox or your configured service. Visual Search shares a Litterbox link with Google Lens. Web editing opens the image in Photopea.")
                    Text("Version \(appVersion)")
                        .font(.studioBody)
                        .foregroundStyle(GlassInk.secondary)
                }
                GroupedRow(label: "Updates") { SuiteUpdateControls() }
                GroupedRow(label: "Made by") {
                    Text("Munasib Apurbo")
                        .font(.studioBody)
                        .foregroundStyle(GlassInk.secondary)
                }
            }
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            GroupedSection(title: "Permissions") {
                permissionRow(
                    symbol: "tv.and.mediabox",
                    title: "Screen Recording",
                    allowed: state.hasAccess,
                    action: { app.openScreenRecordingSettings() }
                )
                permissionRow(
                    symbol: "mic",
                    title: "Microphone",
                    allowed: micAllowed,
                    action: {
                        requestMedia(.audio, pane: "Microphone")
                    }
                )
                permissionRow(
                    symbol: "camera",
                    title: "Camera",
                    allowed: camAllowed,
                    action: {
                        requestMedia(.video, pane: "Camera")
                    }
                )
                permissionRow(
                    symbol: "figure.stand",
                    title: "Accessibility",
                    allowed: axAllowed,
                    action: {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                )
            }
        }
        .onAppear { refreshAllPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAllPermissions()
        }
    }

    private func requestMedia(_ type: AVMediaType, pane: String) {
        if AVCaptureDevice.authorizationStatus(for: type) == .notDetermined {
            AVCaptureDevice.requestAccess(for: type) { _ in
                Task { @MainActor in refreshAllPermissions() }
            }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refreshAllPermissions() {
        app.refreshAccess()
        micAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        camAllowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        axAllowed = AXIsProcessTrusted()
    }

    private func permissionRow(symbol: String, title: String, allowed: Bool, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: Space.m) {
            Image(systemName: symbol)
                .font(.system(size: SuiteIcon.row, weight: .medium))
                .imageScale(.medium)
                .foregroundStyle(allowed ? Color.primary : GlassInk.secondary)
                .frame(width: SuiteIcon.rowFrame, height: SuiteIcon.rowFrame)
                .accessibilityHidden(true)
            Text(title).font(.studioBody)
            Spacer(minLength: Space.s)
            if allowed {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .imageScale(.medium)
                    Text("Allowed").font(.studioMeta.weight(.medium))
                }
                .foregroundStyle(GlassInk.secondary)
                .fixedSize()
            } else {
                Button("Allow", action: action)
                    .buttonStyle(.glassCapsule(.prominent, size: .small))
                    .fixedSize()
            }
        }
        .frame(minHeight: Hit.row)
    }

    private var capture: some View {
        Group {
            GroupedSection(title: "Behavior") {
                GroupedRow(label: "Self-timer") {
                    SettingsSegment(options: CaptureDelay.allCases, selection: $state.functions.captureDelay, title: \.title)
                }
                SettingSwitchRow(
                    title: "Auto-detect",
                    isOn: $state.functions.autoDetectSnip
                )
                .help("Highlight windows under the cursor in Area mode")
                SettingSwitchRow(
                    title: "Sound",
                    isOn: $state.functions.captureSound
                )
            }
            GroupedSection(title: "Content") {
                SettingSwitchRow(title: "Cursor", isOn: $state.functions.includeCursor)
                SettingSwitchRow(
                    title: "Shadow",
                    isOn: $state.functions.windowShadow
                )
                .help("Keep native drop shadow on Window captures")
                SettingSwitchRow(title: "Hide icons", isOn: $state.functions.hideDesktopIcons)
                SettingSwitchRow(
                    title: "Clean wallpaper",
                    isOn: $state.functions.cleanWallpaper
                )
                .help("Replace desktop wallpaper with a clean backdrop")
            }
            GroupedSection(title: "Guides") {
                SettingSwitchRow(title: "Crosshair", isOn: $state.functions.showCrosshair)
                SettingSwitchRow(
                    title: "Magnifier",
                    isOn: $state.functions.showMagnifier
                )
                .help("8× loupe with #HEX color readout (press C to copy)")
                SettingSwitchRow(
                    title: "Dimensions",
                    isOn: $state.functions.showSelectionSize
                )
                .help("Display live width × height while selecting")
            }
            GroupedSection(title: "After Capture") {
                SettingSwitchRow(
                    title: "Quick Access",
                    isOn: $state.functions.quickAccessOverlay
                )
                .help("Show a floating corner preview card before opening the editor")
                if state.functions.quickAccessOverlay {
                    GroupedRow(label: "Corner") {
                        PillMenuButton(
                            options: QuickAccessCorner.allCases,
                            selection: $state.functions.quickAccessCorner,
                            label: \.title
                        )
                    }
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: state.functions.quickAccessOverlay)
        }
    }

    private var recording: some View {
        Group {
            GroupedSection(title: "Capture") {
                GroupedRow(label: "Frame rate") {
                    GlassSegmented(
                        selection: $state.recording.fps,
                        options: [(30, "30 fps"), (60, "60 fps")],
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Frame rate")
                }
                GroupedRow(label: "Countdown") {
                    GlassSegmented(
                        selection: $state.recording.countdownSeconds,
                        options: [(0, "Off"), (3, "3s"), (5, "5s")],
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Countdown")
                }
                SettingSwitchRow(title: "System audio", isOn: $state.recording.capturesSystemAudio)
                SettingSwitchRow(title: "Microphone", isOn: $state.recording.capturesMic)
                SettingSwitchRow(title: "Webcam", isOn: $state.recording.capturesWebcam)
                SettingSwitchRow(title: "Show cursor", isOn: $state.recording.includesSystemCursor)
            }
            GroupedSection(title: "Export") {
                GroupedRow(label: "Format") {
                    GlassSegmented(
                        selection: $state.recordingFormat,
                        options: RecordingExportFormat.allCases.map { ($0, $0.title) },
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    .accessibilityLabel("Format")
                }
                GroupedRow(label: "Resolution") {
                    PillMenuButton(
                        options: RecordingResolutionPreset.allCases,
                        selection: $state.recordingResolution,
                        label: \.title
                    )
                    .accessibilityLabel("Resolution")
                    .accessibilityValue(state.recordingResolution.title)
                }
            }
        }
    }

    private var export: some View {
        Group {
            GroupedSection(title: "Image") {
                GroupedRow(label: "Format") {
                    SettingsSegment(options: ExportFormat.allCases, selection: $state.format, title: \.rawValue)
                }
                GroupedRow(label: "Quality") {
                    if state.format.supportsQuality {
                        PillMenuButton(options: ExportQuality.allCases, selection: $state.functions.exportQuality, label: \.title)
                    } else {
                        Text("Lossless")
                            .font(.studioDetail.weight(.medium))
                            .foregroundStyle(GlassInk.secondary)
                    }
                }
                SettingSwitchRow(
                    title: "Export at 1×",
                    isOn: $state.functions.downscaleTo1x
                )
                .help("Downscale Retina captures to standard 1× resolution")
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: state.format)
            GroupedSection(title: "Save") {
                GroupedRow(label: "Folder") {
                    HStack(spacing: 8) {
                        Button { app.openFolder() } label: {
                            Label(state.folder.lastPathComponent.isEmpty ? state.folder.path : state.folder.lastPathComponent,
                                  systemImage: "folder")
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .buttonStyle(.glassCapsule(size: .small))
                        .frame(maxWidth: 158, alignment: .trailing)
                        .help(state.folder.path)

                        Button("Choose") { app.chooseFolder() }
                            .buttonStyle(.glassCapsule(.prominent, size: .small))
                    }
                }
                GroupedRow(label: "Prefix") {
                    TextField("Stillframe", text: $state.functions.filenamePrefix)
                        .textFieldStyle(.plain)
                        .font(.studioDetail)
                        .padding(.horizontal, 12)
                        .frame(width: 190, height: Hit.small)
                        .nestedSurface(Capsule(), role: .track)
                        .help("Example: \(ImageFile.suggestedName(prefix: state.functions.filenamePrefix)).\(state.format.ext)")
                }
                SettingSwitchRow(
                    title: "Copy on save",
                    isOn: $state.functions.copyOnSave
                )
                .help("Also copy saved captures to the clipboard")
            }
            GroupedSection(title: "Sharing") {
                GroupedRow(label: "Expiry") {
                    PillMenuButton(options: LinkExpiration.allCases, selection: $state.functions.linkExpiration, label: \.title)
                }
                GroupedRow(label: "Upload URL") {
                    TextField("Litterbox", text: $state.functions.customUploadURL)
                        .textFieldStyle(.plain)
                        .font(.studioDetail)
                        .padding(.horizontal, 12)
                        .frame(width: 190, height: Hit.small)
                        .nestedSurface(Capsule(), role: .track)
                        .help("Optional HTTPS upload webhook; leave blank for Litterbox")
                }
            }
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            ForEach(ShortcutGroup.allCases, id: \.self) { group in
                GroupedSection(title: group.rawValue) {
                    ForEach(ShortcutAction.visibleCases(for: group), id: \.self) { action in
                        GroupedRow(label: action.title, symbol: action.symbol) {
                            ShortcutRecorder(combo: state.shortcuts.combo(for: action), allowSingleKey: !action.isGlobal,
                                             actionTitle: action.title) { app.updateShortcut(action, combo: $0) }
                        }
                    }
                }
            }
        }
    }
}

private struct SettingsDestinationButton: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    @State private var clickTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if !reduceMotion { clickTick += 1 }
            action()
        } label: {
            HStack(spacing: Space.s) {
                HoverSymbol(
                    systemName: symbol,
                    size: 13.5,
                    weight: .medium,
                    active: selected,
                    hoverTick: clickTick
                )
                .frame(width: 16)
                .accessibilityHidden(true)
                Text(title).lineLimit(1)
            }
            .font(.studioBody.weight(selected ? .semibold : .regular))
            .padding(.horizontal, Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Hit.regular)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsDestinationStyle(selected: selected, hovered: hovered))
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SettingsDestinationStyle: ButtonStyle {
    let selected: Bool
    let hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: Corner.inner, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.18 : selected ? 0.12 : hovered ? 0.06 : 0))
            }
    }
}
