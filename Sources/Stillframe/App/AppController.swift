import AppKit
import ImageIO
@preconcurrency import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    weak static var shared: AppController?
    let state: StudioState
    let recorder = ScreenRecorderEngine()
    lazy var capture = CaptureSession(owner: self)
    lazy var quickAccess = QuickAccessManager(owner: self)
    private let hotkey = GlobalHotKey()
    private(set) var studioWindow: NSWindow?
    private(set) var settingsWindow: SettingsWindow?
    private var recordingWindows: [RecordingEditorWindow] = []
    private(set) var lastExternalApp: NSRunningApplication?
    private var statusItem: NSStatusItem?
    private var workspaceObserver: NSObjectProtocol?
    private var keyWindowObserver: NSObjectProtocol?
    private final class WeakWindow {
        weak var value: NSWindow?
        init(_ value: NSWindow) { self.value = value }
    }
    private var windowMRU: [WeakWindow] = []
    private var pinnedWindows: [PinnedWindow] = []
    private var webWindows: [NSWindow: WebEditor] = [:]
    private var noticeTask: Task<Void, Never>?
    private var pendingFile: URL?
    private var importTask: Task<Void, Never>?

    init(state: StudioState = StudioState()) { self.state = state }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        SuiteUpdates.shared.start()
        SuiteAppearanceSync.start(fallbackBundleID: "com.stillframe.capture") { [weak self] appPref, _ in
            self?.applyAppearanceToWindows(preference: appPref)
        }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = front
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor [weak self] in
                self?.lastExternalApp = app
            }
        }
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let win = note.object as? NSWindow else { return }
            Task { @MainActor [weak self] in
                self?.noteActiveWindow(win)
            }
        }
        // SwiftUI receives this via Environment. Refresh existing AppKit
        // tool strips, pinned controls and banners without reopening them.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        configureMenus()
        hotkey.onPress = { [weak self] action in
            guard let self else { return }
            switch action {
            case .capture: capture.start(.area)
            case .recordScreen:
                if recorder.isRecording {
                    Task { await recorder.stop() }
                } else {
                    capture.startRecordArea(config: state.recording, display: nil)
                }
            case .captureArea: capture.start(.area)
            case .captureWindow: capture.start(.window)
            case .captureScreen: capture.start(.display)
            case .captureScroll: capture.startScrollCapture()
            case .captureOCR: capture.startOCRCapture()
            case .capturePrevious: capture.capturePreviousArea()
            case .openStudio: showStudio()
            }
        }
        refreshAccess()
        syncHotKeys()
        updateStatusIcon()
        applyActivationPolicy()
        recorder.onFinished = { [weak self] project, url in
            guard let self else { return }
            state.recordRecording(project, url: url)
            openRecordingWindow(project: project)
        }
        recorder.onError = { [weak self] message in
            self?.alert("Recording failed", detail: message)
        }
        recorder.onNotice = { [weak self] message in
            self?.notice(message)
        }
        recorder.onCancelled = { [weak self] in
            self?.showStudio(page: .record)
        }
        if let file = pendingFile {
            pendingFile = nil
            handleIncomingURL(file)
        }
    }

    @objc private func displayOptionsChanged(_ notification: Notification) {
        NotificationCenter.default.post(name: GlassKeys.didChangeNotification, object: nil)
    }

    // Login items and session restoration do not always carry a login Apple event.
    // Start as a menu bar agent even with older "Open studio at launch" preferences.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let first = urls.first else { return }
        if statusItem == nil { pendingFile = first } else { handleIncomingURL(first) }
    }

    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ext == "sfrec" || ext == "mov" || ext == "mp4" || ext == "m4v" {
                openRecording(url)
            } else {
                editFile(url)
            }
            return true
        }
        guard url.scheme?.lowercased() == "stillframe" else { return false }
        let rawHost = url.host ?? ""
        let route = (rawHost.isEmpty ? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) : rawHost).lowercased()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let param: (String) -> String? = { name in query.first { $0.name == name }?.value }
        let delayOverride = param("delay").flatMap(Int.init).map { min(max(0, $0), 60) }

        switch route {
        case "capture":
            switch param("mode")?.lowercased() {
            case "window": capture.start(.window, delayOverride: delayOverride)
            case "screen", "display": capture.start(.display, delayOverride: delayOverride)
            case "scroll": capture.startScrollCapture(delayOverride: delayOverride)
            case "ocr": capture.startOCRCapture(delayOverride: delayOverride)
            default: capture.start(.area, delayOverride: delayOverride)
            }
        case "record":
            showStudio(page: .record)
        case "scroll":
            capture.startScrollCapture(delayOverride: delayOverride)
        case "ocr":
            capture.startOCRCapture(delayOverride: delayOverride)
        case "capture-previous", "previous":
            capture.capturePreviousArea()
        case "studio", "screenshot", "menubar", "menu-bar":
            showStudio(page: .screenshot)
        case "library":
            showLibrary()
        case "settings":
            openSettingsWindow()
        case "open":
            guard let path = param("path"), !path.isEmpty else { return false }
            let target = URL(fileURLWithPath: path).standardizedFileURL
            let values = try? target.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
            guard values?.isRegularFile == true, values?.isReadable == true else { return false }
            editFile(target)
        case "":
            showStudio()
        default:
            return false
        }
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) { refreshAccess() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Ignore restoration callbacks during bootstrap. Handle an intentional
        // reopen ourselves so AppKit never creates a second untitled window.
        guard statusItem != nil else { return false }
        handleReopen()
        return false
    }

    private func isRestorableAppWindow(_ window: NSWindow) -> Bool {
        if window === studioWindow || window === settingsWindow { return true }
        if let rec = window as? RecordingEditorWindow, recordingWindows.contains(where: { $0 === rec }) { return true }
        if webWindows[window] != nil { return true }
        if let pin = window as? PinnedWindow, pinnedWindows.contains(where: { $0 === pin }) { return true }
        return false
    }

    func noteActiveWindow(_ window: NSWindow) {
        guard isRestorableAppWindow(window) else { return }
        windowMRU.removeAll { $0.value == nil || $0.value === window }
        windowMRU.append(WeakWindow(window))
    }

    func bestReopenWindow() -> NSWindow? {
        windowMRU.removeAll { $0.value == nil }
        for entry in windowMRU.reversed() {
            guard let win = entry.value, isRestorableAppWindow(win), win.isVisible || win.isMiniaturized else { continue }
            return win
        }
        if let rec = recordingWindows.reversed().first(where: { $0.isVisible || $0.isMiniaturized }) { return rec }
        if let web = webWindows.keys.first(where: { $0.isVisible || $0.isMiniaturized }) { return web }
        if let settings = settingsWindow, settings.isVisible || settings.isMiniaturized { return settings }
        if let studio = studioWindow, studio.isVisible || studio.isMiniaturized { return studio }
        return pinnedWindows.reversed().first(where: { $0.isVisible || $0.isMiniaturized })
    }

    @discardableResult
    func handleReopen() -> NSWindow? {
        if capture.active {
            capture.focus()
            return capture.windows.first
        }
        if let target = bestReopenWindow() {
            if target.isMiniaturized { target.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            target.makeKeyAndOrderFront(nil)
            noteActiveWindow(target)
            return target
        }
        showStudio()
        return studioWindow
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        noteActiveWindow(window)
    }

    func windowDidBecomeMain(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        noteActiveWindow(window)
    }

    func applyAppearanceToWindows(preference: AppearancePreference? = nil) {
        let pref = preference ?? (AppearancePreference(rawValue: UserDefaults.standard.string(forKey: GlassKeys.appearance) ?? "") ?? .system)
        NSApp.appearance = pref.nsAppearance
        for window in NSApp.windows {
            applyConfiguredAppearance(to: window, preference: pref)
        }
    }

    func applyActivationPolicy() {
        let hasVisibleMainWindows = studioWindow?.isVisible == true
            || settingsWindow?.isVisible == true
            || !recordingWindows.isEmpty
            || !webWindows.isEmpty
        let desired: NSApplication.ActivationPolicy = (!state.functions.menuBarOnly && hasVisibleMainWindows) ? .regular : .accessory
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }

    func makeStudio() {
        if studioWindow != nil { return }
        let screen = NSScreen.underPointer?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = CGSize(width: min(760, screen.width - 32), height: min(540, screen.height - 36))
        let window = StudioWindow(size: size, state: state) { [weak self] in
            self?.openSettingsWindow()
        }
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.contentMinSize = NSSize(width: 680, height: 480)
        window.minSize = NSSize(width: 680, height: 480)
        let hosting = NSHostingView(rootView: StudioView(state: state, app: self))
        hosting.sizingOptions = []
        window.contentView = hosting
        applyConfiguredAppearance(to: window)
        if !window.setFrameUsingName("StillframeStudioCompact") { window.center() }
        window.setFrameAutosaveName("StillframeStudioCompact")
        studioWindow = window
    }

    func openSettingsWindow() {
        refreshAccess()
        if settingsWindow == nil {
            let win = SettingsWindow(state: state, app: self)
            win.delegate = self
            settingsWindow = win
        }
        applyConfiguredAppearance(to: settingsWindow)
        if !state.functions.menuBarOnly, NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        if let settingsWindow { noteActiveWindow(settingsWindow) }
    }

    func appWindowsForRecordingHide() -> [NSWindow] {
        var result: [NSWindow] = []
        if let studioWindow { result.append(studioWindow) }
        if let settingsWindow { result.append(settingsWindow) }
        result.append(contentsOf: recordingWindows)
        return result
    }

    private func ownExcludedWindowIDs() -> Set<CGWindowID> {
        Set(appWindowsForRecordingHide().compactMap { $0.windowNumber > 0 ? CGWindowID($0.windowNumber) : nil })
    }

    private func hideOwnWindowsForRecording() {
        for win in appWindowsForRecordingHide() {
            win.orderOut(nil)
        }
    }

    func startRecording(config: RecordingConfig, display: SCDisplay?, window: SCWindow?) {
        guard requestAccess() else { return }
        if config.sourceKind == .area {
            capture.startRecordArea(config: config, display: display)
            return
        }
        let excluded = ownExcludedWindowIDs()
        hideOwnWindowsForRecording()
        Task { @MainActor in
            await recorder.start(
                config: config,
                display: display,
                window: window,
                folder: state.folder,
                excludedWindowIDs: excluded
            )
        }
    }

    func beginWindowRecording(config: RecordingConfig, window: SCWindow) {
        let excluded = ownExcludedWindowIDs()
        hideOwnWindowsForRecording()
        Task { @MainActor in
            await recorder.start(
                config: config,
                display: nil,
                window: window,
                folder: state.folder,
                excludedWindowIDs: excluded
            )
        }
    }

    func beginDisplayRecording(config: RecordingConfig, displayID: CGDirectDisplayID, fallbackDisplay: SCDisplay?) {
        let excluded = ownExcludedWindowIDs()
        hideOwnWindowsForRecording()
        Task { @MainActor in
            let targetDisplay: SCDisplay?
            if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
                targetDisplay = content.displays.first { $0.displayID == displayID } ?? fallbackDisplay ?? content.displays.first
            } else {
                targetDisplay = fallbackDisplay
            }
            await recorder.start(
                config: config,
                display: targetDisplay,
                window: nil,
                folder: state.folder,
                excludedWindowIDs: excluded
            )
        }
    }

    func beginAreaRecording(config: RecordingConfig, displayID: CGDirectDisplayID, fallbackDisplay: SCDisplay?, areaRect: CGRect) {
        let excluded = ownExcludedWindowIDs()
        hideOwnWindowsForRecording()
        Task { @MainActor in
            let targetDisplay: SCDisplay?
            if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
                targetDisplay = content.displays.first { $0.displayID == displayID } ?? fallbackDisplay ?? content.displays.first
            } else {
                targetDisplay = fallbackDisplay
            }
            await recorder.start(
                config: config,
                display: targetDisplay,
                window: nil,
                areaRect: areaRect,
                folder: state.folder,
                excludedWindowIDs: excluded
            )
        }
    }

    @objc func openVideo() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        var types: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie]
        if let sfrecType = UTType(filenameExtension: "sfrec") {
            types.insert(sfrecType, at: 0)
        }
        panel.allowedContentTypes = types
        panel.treatsFilePackagesAsDirectories = false
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = state.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openRecording(url)
    }

    func openRecording(_ url: URL) {
        Task { [weak self] in
            do {
                let project = try await RecordingProject.load(from: url)
                guard let file = project.screenURL, FileManager.default.isReadableFile(atPath: file.path) else {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                self?.openRecordingWindow(project: project)
            } catch {
                self?.showError("Could not open recording", error: error)
            }
        }
    }

    func openRecordingWindow(project: RecordingProject) {
        if let bundle = project.bundleURL?.standardizedFileURL,
           let existing = recordingWindows.first(where: {
               $0.viewModel.project.bundleURL?.standardizedFileURL == bundle
                   && $0.viewModel.project.screenFilename == project.screenFilename
           }) {
            if !state.functions.menuBarOnly, NSApp.activationPolicy() != .regular {
                NSApp.setActivationPolicy(.regular)
            }
            NSApp.activate(ignoringOtherApps: true)
            existing.deminiaturize(nil)
            existing.makeKeyAndOrderFront(nil)
            noteActiveWindow(existing)
            return
        }
        let win = RecordingEditorWindow(project: project, app: self)
        win.delegate = self
        recordingWindows.append(win)
        if !state.functions.menuBarOnly, NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        noteActiveWindow(win)
    }

    func showStudio(page: StudioPage? = nil) {
        if capture.active { capture.focus(); return }
        if let page { state.page = page }
        refreshAccess()
        let isNew = studioWindow == nil
        if isNew { makeStudio() }
        if !state.functions.menuBarOnly, NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if studioWindow?.isMiniaturized == true { studioWindow?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        if isNew, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let studioWindow {
            studioWindow.alphaValue = 0
            studioWindow.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                studioWindow.animator().alphaValue = 1
            }
        } else {
            studioWindow?.makeKeyAndOrderFront(nil)
        }
        if let studioWindow { noteActiveWindow(studioWindow) }
    }

    func toggleStudio() {
        if let studioWindow, studioWindow.isVisible, !studioWindow.isMiniaturized, NSApp.isActive {
            studioWindow.performClose(nil)
        } else {
            showStudio()
        }
    }

    @objc private func openStudioPage() { showStudio(page: .screenshot) }
    @objc private func openRecordPage() { showStudio(page: .record) }
    @objc private func showSettings() { openSettingsWindow() }
    @objc private func showLibrary() {
        guard !capture.active else { capture.focus(); return }
        state.showingHistory = true
        showStudio()
    }
    @objc private func newCapture() { capture.start(state.mode, excludeOwnPopups: true) }
    @objc private func area() { capture.start(.area, excludeOwnPopups: true) }
    @objc private func windowShot() { capture.start(.window, excludeOwnPopups: true) }
    @objc private func displayShot() { capture.start(.display, excludeOwnPopups: true) }
    @objc private func scrollShot() { capture.startScrollCapture(excludeOwnPopups: true) }
    @objc private func ocrShot() { capture.startOCRCapture(excludeOwnPopups: true) }
    @objc private func previousAreaShot() { capture.capturePreviousArea() }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if capture.active { capture.focus(); return }
        let event = NSApp.currentEvent
        let isSecondary = event?.type == .rightMouseDown
            || event?.modifierFlags.contains(.control) == true
        if isSecondary {
            switch state.functions.menuBarRightClick {
            case .menu: showContextMenu()
            case .capture: capture.start(state.mode, excludeOwnPopups: true)
            case .studio: toggleStudio()
            }
            return
        }
        switch state.functions.menuBarClick {
        case .menu: showContextMenu()
        case .capture: capture.start(state.mode, excludeOwnPopups: true)
        case .area: capture.start(.area, excludeOwnPopups: true)
        case .window: capture.start(.window, excludeOwnPopups: true)
        case .display: capture.start(.display, excludeOwnPopups: true)
        case .scroll: capture.startScrollCapture(excludeOwnPopups: true)
        case .ocr: capture.startOCRCapture(excludeOwnPopups: true)
        case .previous: capture.capturePreviousArea()
        case .studio: toggleStudio()
        }
    }

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        func addItem(_ title: String, _ action: Selector, symbol: String, key: String = "", combo: KeyCombo? = nil, target: AnyObject? = nil, enabled: Bool = true) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            if let combo, key.isEmpty, let char = combo.keyEquivalentCharacter {
                entry.keyEquivalent = char
                entry.keyEquivalentModifierMask = combo.modifierFlags
            }
            entry.target = target ?? self
            entry.isEnabled = enabled
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular, scale: .medium))
        }
        func combo(for mode: ShortcutAction, fallbackCapture: Bool = false) -> KeyCombo? {
            if let direct = state.shortcuts.combo(for: mode) { return direct }
            return fallbackCapture ? state.shortcuts.combo(for: .capture) : nil
        }
        for item in FunctionConfig.normalizeMenuBarCaptureItems(state.functions.menuBarCaptureItems) {
            switch item {
            case .capture: addItem("Capture", #selector(area), symbol: item.symbol, combo: combo(for: .capture) ?? combo(for: .captureArea))
            case .area: addItem("Area", #selector(area), symbol: item.symbol, combo: combo(for: .captureArea, fallbackCapture: state.mode == .area))
            case .window: addItem("Window", #selector(windowShot), symbol: item.symbol, combo: combo(for: .captureWindow, fallbackCapture: state.mode == .window))
            case .display: addItem("Screen", #selector(displayShot), symbol: item.symbol, combo: combo(for: .captureScreen, fallbackCapture: state.mode == .display))
            case .scroll: addItem("Scrolling Capture", #selector(scrollShot), symbol: item.symbol, combo: combo(for: .captureScroll))
            case .ocr: addItem("Recognize Text", #selector(ocrShot), symbol: item.symbol, combo: combo(for: .captureOCR))
            case .previous: addItem("Previous Area", #selector(previousAreaShot), symbol: item.symbol, combo: combo(for: .capturePrevious), enabled: state.lastCaptureArea != nil)
            }
        }
        menu.addItem(.separator())
        addItem("Record Screen", #selector(openRecordPage), symbol: "record.circle", combo: combo(for: .recordScreen))
        addItem("Studio", #selector(openStudioPage), symbol: "macwindow.badge.plus", combo: combo(for: .openStudio))
        addItem("Library", #selector(showLibrary), symbol: "square.grid.2x2")
        SuiteUpdates.shared.addUpdateIfAvailable(to: menu)
        addItem("Settings", #selector(showSettings), symbol: "gearshape", key: ",")
        menu.addItem(.separator())
        addItem("Quit Still Frame", #selector(NSApplication.terminate(_:)), symbol: "power", key: "q", target: NSApp)
        return menu
    }

    private func showContextMenu() {
        guard let button = statusItem?.button else { return }
        let menu = buildContextMenu()
        button.highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
        button.highlight(false)
    }

    func refreshAccess() { state.hasAccess = CGPreflightScreenCaptureAccess() }

    @discardableResult
    func requestAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() {
            state.hasAccess = true
            return true
        }
        state.hasAccess = false
        if studioWindow?.isVisible != true { showStudio() }
        return false
    }

    func openScreenRecordingSettings() {
        if CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() {
            state.hasAccess = true
            return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openFolder() {
        do {
            try FileManager.default.createDirectory(at: state.folder, withIntermediateDirectories: true)
            if !NSWorkspace.shared.open(state.folder) { throw CocoaError(.fileReadUnknown) }
        } catch {
            showError("Couldn’t open the save folder", error: error)
        }
    }

    func chooseFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = state.folder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { state.folder = url }
    }

    @objc func openImage() {
        guard !capture.active else { capture.focus(); return }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url { editFile(url) }
    }

    private func decodeImage(at url: URL) async -> CGImage? {
        if !FileManager.default.fileExists(atPath: url.path) {
            state.pruneMissingFiles()
        }
        return await ImageFile.decode(url)
    }

    func editFile(_ url: URL) {
        guard !capture.active else { capture.focus(); return }
        importTask?.cancel()
        importTask = Task { [weak self] in
            guard let self else { return }
            let image = await decodeImage(at: url)
            guard !Task.isCancelled else { return }
            importTask = nil
            guard !capture.active else { return }
            guard let image else { showError("Couldn’t open image", error: FileFailure.read); return }
            capture.edit(image, title: url.lastPathComponent)
        }
    }

    func copyFile(_ url: URL) {
        Task {
            do {
                guard let image = await decodeImage(at: url) else { throw FileFailure.read }
                let payload = try await CaptureClipboard.prepare(image)
                try CaptureClipboard.write(payload)
                notice("Copied to clipboard")
            } catch { showError("Couldn’t copy image", error: error) }
        }
    }

    func pinFile(_ url: URL) {
        Task {
            guard let image = await decodeImage(at: url) else {
                showError("Couldn’t open image", error: FileFailure.read)
                return
            }
            pinImage(image)
        }
    }

    func deleteFile(_ capture: SavedCapture) {
        do {
            let trashed = try state.delete(capture)
            notice(trashed ? "Moved to Trash" : "Removed")
        } catch {
            showError("Couldn’t delete image", error: error)
        }
    }

    func combineCaptures(_ items: [SavedCapture], direction: StitchDirection) {
        guard items.count >= 2 else { return }
        Task {
            var images: [CGImage] = []
            for item in items {
                if let img = await ImageFile.decode(item.url) {
                    images.append(img)
                }
            }
            guard images.count >= 2 else {
                showError("Couldn’t combine images", error: FileFailure.read)
                return
            }
            let combined = await Task.detached(priority: .userInitiated) {
                ImageStitcher.combine(images, direction: direction)
            }.value
            guard let stitched = combined else {
                showError("Couldn’t combine images", error: FileFailure.read)
                return
            }
            capture.edit(stitched, title: "Combined")
        }
    }

    func pinImage(_ image: CGImage, logicalScale: CGFloat? = nil) {
        let pinned = PinnedWindow(
            image: image,
            logicalScale: logicalScale,
            onCopy: { [weak self] img in
                guard let self else { return }
                let downscale = state.functions.downscaleTo1x
                let scale = logicalScale ?? 1
                let exportImg = (downscale && scale > 1.01) ? MarkupSnapshot.downscale(img, factor: scale) : img
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        let payload = try await CaptureClipboard.prepare(exportImg)
                        try CaptureClipboard.write(payload)
                        notice("Copied to clipboard")
                    } catch { showError("Couldn’t copy image", error: error) }
                }
            },
            onSave: { [weak self] img in
                guard let self else { return }
                let folder = state.folder, format = state.format
                let quality = state.functions.exportQuality.value
                let prefix = state.functions.filenamePrefix
                let copyOnSave = state.functions.copyOnSave
                let downscale = state.functions.downscaleTo1x
                let scale = logicalScale ?? 1
                let exportImg = (downscale && scale > 1.01) ? MarkupSnapshot.downscale(img, factor: scale) : img
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        let url = try await ImageFile.quickSave(
                            exportImg, to: folder, format: format, quality: quality, prefix: prefix
                        )
                        state.record(url, image: exportImg)
                        if copyOnSave {
                            let payload = try await CaptureClipboard.prepare(exportImg)
                            try CaptureClipboard.write(payload)
                        }
                        notice(copyOnSave ? "Saved & Copied" : "Saved")
                    } catch { showError("Couldn’t save image", error: error) }
                }
            },
            onEdit: { [weak self] img, scale in
                self?.capture.edit(img, title: "Pinned", logicalScale: scale)
            },
            onClose: { [weak self] win in
                self?.pinnedWindows.removeAll { $0 === win }
                self?.windowMRU.removeAll { $0.value == nil || $0.value === win }
            }
        )
        pinnedWindows.append(pinned)
        pinned.makeKeyAndOrderFront(nil)
        noteActiveWindow(pinned)
    }

    func updateShortcut(_ action: ShortcutAction, combo: KeyCombo?) {
        let previous = state.shortcuts
        state.shortcuts.set(combo, for: action)
        if action.isGlobal {
            let failed = hotkey.sync(state.shortcuts.globalCombos)
            if !failed.isEmpty {
                state.shortcuts = previous
                _ = hotkey.sync(previous.globalCombos)
                alert("Shortcut Unavailable", detail: "Already claimed by macOS or another app.")
            }
        }
        updateStatusIcon()
    }

    func syncHotKeys() {
        let failed = hotkey.sync(state.shortcuts.globalCombos)
        if !failed.isEmpty {
            notice("Shortcut conflict")
        }
        updateStatusIcon()
    }

    func notice(_ message: String) {
        noticeTask?.cancel()
        state.message = message
        let check = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: message)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium, scale: .medium))
        check?.isTemplate = true
        statusItem?.button?.image = check
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            state.message = nil
            updateStatusIcon()
        }
    }

    private func updateStatusIcon() {
        let icon = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Still Frame")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium, scale: .medium))
        icon?.isTemplate = true
        statusItem?.button?.image = icon
        if let combo = state.shortcuts.combo(for: .capture) {
            statusItem?.button?.toolTip = "Still Frame · " + combo.legend
        } else {
            statusItem?.button?.toolTip = "Still Frame"
        }
    }

    func alert(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
    func confirm(_ title: String, detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func confirmDestructive(_ title: String, detail: String, button: String, onConfirm: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        let primary = alert.addButton(withTitle: button)
        primary.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        if let window = studioWindow, window.isVisible, !window.isMiniaturized {
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn {
                    onConfirm()
                }
            }
        } else if alert.runModal() == .alertFirstButtonReturn {
            onConfirm()
        }
    }
    func showError(_ title: String, error: Error) { alert(title, detail: error.localizedDescription) }

    private func configureMenus() {
        let main = NSMenu()
        func group(_ name: String) -> NSMenu {
            let outer = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            let inner = NSMenu(title: name)
            main.addItem(outer); outer.submenu = inner
            return inner
        }
        func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", to target: AnyObject? = nil) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = target
        }
        let app = group("Still Frame")
        item(app, "About Still Frame", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), to: NSApp)
        item(app, "Settings", #selector(showSettings), ",", to: self)
        app.addItem(.separator())
        item(app, "Hide Still Frame", #selector(NSApplication.hide(_:)), "h", to: NSApp)
        item(app, "Quit Still Frame", #selector(NSApplication.terminate(_:)), "q", to: NSApp)
        let file = group("File")
        item(file, "New Capture", #selector(newCapture), "n", to: self)
        item(file, "Record Screen", #selector(openRecordPage), "r", to: self)
        item(file, "Open Image", #selector(openImage), "o", to: self)
        item(file, "Open Video", #selector(openVideo), to: self)
        file.addItem(.separator())
        item(file, "Close Window", #selector(NSWindow.performClose(_:)), "w")
        let edit = group("Edit")
        item(edit, "Undo", Selector(("undo:")), "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        item(edit, "Cut", #selector(NSText.cut(_:)), "x")
        item(edit, "Copy", #selector(NSText.copy(_:)), "c")
        item(edit, "Paste", #selector(NSText.paste(_:)), "v")
        item(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        let window = group("Window")
        item(window, "Studio", #selector(openStudioPage), to: self)
        item(window, "Library", #selector(showLibrary), to: self)
        item(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        NSApp.windowsMenu = window
        NSApp.mainMenu = main

        let bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = bar
        bar.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        bar.button?.target = self
        bar.button?.action = #selector(statusItemClicked(_:))
    }

    func openWebEditor(_ image: CGImage) {
        do {
            let editor = try WebEditor(image: image)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Photopea"
            window.contentView = editor.view
            window.isReleasedWhenClosed = false
            window.delegate = self
            webWindows[window] = editor
            editor.onSave = { [weak self] data in self?.saveWebEdit(data) }
            window.center(); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
            noteActiveWindow(window)
        } catch { showError("Photopea failed", error: error) }
    }
    private func saveWebEdit(_ data: Data) {
        let copyOnSave = state.functions.copyOnSave
        let folder = state.folder
        let prefix = state.functions.filenamePrefix
        Task { [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(source, 0, nil)
            }.value
            guard let self else { return }
            guard let image = decoded else {
                showError("Export failed", error: FileFailure.encode)
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.canCreateDirectories = true
            panel.directoryURL = folder
            panel.nameFieldStringValue = ImageFile.suggestedName(prefix: prefix) + ".png"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try data.write(to: url, options: .atomic)
                }.value
                state.record(url, image: image)
                if copyOnSave {
                    if let payload = try? await CaptureClipboard.prepare(image) {
                        try? CaptureClipboard.write(payload)
                    }
                }
                notice("Saved")
            } catch { showError("Save failed", error: error) }
        }
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let minS = sender.minSize
        return NSSize(
            width: max(frameSize.width, minS.width),
            height: max(frameSize.height, minS.height)
        )
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === studioWindow || window is RecordingEditorWindow else { return }
        let minW = window.minSize.width
        let minH = window.minSize.height
        let frame = window.frame
        if frame.width + 0.5 < minW || frame.height + 0.5 < minH {
            let clampedW = max(frame.width, minW)
            let clampedH = max(frame.height, minH)
            let newOriginY = frame.maxY - clampedH
            window.setFrame(NSRect(x: frame.minX, y: newOriginY, width: clampedW, height: clampedH), display: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windowMRU.removeAll { $0.value == nil || $0.value === window }
        webWindows.removeValue(forKey: window)?.close()
        if let recWin = window as? RecordingEditorWindow {
            recordingWindows.removeAll { $0 === recWin }
        }
        if window === settingsWindow {
            settingsWindow?.delegate = nil
            settingsWindow = nil
        }
        if window === studioWindow {
            studioWindow?.delegate = nil
            studioWindow?.contentView = nil
            studioWindow = nil
            ThumbnailCache.shared.clear()
            RecordingThumbnailCache.shared.clear()
            ImageFile.clearSampleCache()
        }
        applyActivationPolicy()
    }
}
