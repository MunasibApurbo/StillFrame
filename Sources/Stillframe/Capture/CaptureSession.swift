import AppKit
import ScreenCaptureKit

@MainActor final class CaptureSession: NSObject, NSWindowDelegate, NSSharingServicePickerDelegate {
    enum SessionIntent {
        case standard(CaptureMode)
        case scroll
        case ocr
        case recordArea(RecordingConfig, SCDisplay?)
    }

    unowned let owner: AppController
    var windows: [EditorWindow] = []
    var candidates: [CGWindowID: SCWindow] = [:]
    var windowDisplayMeta: [NSWindow: (displayID: CGDirectDisplayID, origin: CGPoint, scale: CGFloat)] = [:]
    var loading: Task<Void, Never>?
    var countdownTask: Task<Void, Never>?
    var activeCountdown: CountdownOverlay?
    var scrollSession: ScrollCaptureSession?
    var upload: Task<Void, Never>?
    var exporting = false
    var picker: NSSharingServicePicker?
    var wasVisible = false
    var hidStudio = false
    var hidOwnWindows: [NSWindow] = []
    var returnToStudio = false
    var previousApp: NSRunningApplication?
    var activeID = UUID()
    var currentIntent: SessionIntent = .standard(.area)
    private let escapeHotKey = EscapeHotKey()
    private var localKeyMonitor: Any?
    var active: Bool { loading != nil || countdownTask != nil || scrollSession != nil || exporting || !windows.isEmpty }
    init(owner: AppController) { self.owner = owner }

    private func syncEscapeHotKey() {
        let needsGlobalEscape = loading != nil
            || countdownTask != nil
            || scrollSession != nil
            || windows.contains { ($0.contentView as? EditorCanvas)?.presentation == .display }
        if needsGlobalEscape {
            escapeHotKey.arm { [weak self] in self?.cancelFromEscape() }
        } else {
            escapeHotKey.disarm()
        }
        if active {
            if localKeyMonitor == nil {
                localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, event.keyCode == 53 else { return event }
                    let mods = event.modifierFlags.intersection(KeyCombo.modifierMask)
                    guard mods.isEmpty else { return event }
                    if self.handleLocalEscape() { return nil }
                    return event
                }
            }
        } else if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    /// Returns true if Escape was consumed by the active capture/editor session.
    func handleLocalEscape() -> Bool {
        guard active else { return false }
        // Let modal save/open/alert panels consume Escape directly.
        if NSApp.modalWindow != nil { return false }
        cancelFromEscape()
        return true
    }

    func cancelFromEscape() {
        if upload != nil {
            upload?.cancel()
            upload = nil
            (windows.first?.contentView as? EditorCanvas)?.busyText = nil
            return
        }
        if let countdown = activeCountdown {
            countdown.cancel()
            end()
            return
        }
        if scrollSession != nil {
            end()
            return
        }
        if let canvas = (NSApp.keyWindow?.contentView as? EditorCanvas) ?? (windows.first?.contentView as? EditorCanvas) {
            if canvas.tools.isShowingBackdropPopover {
                canvas.tools.closePopovers()
                return
            }
            if canvas.textField != nil {
                canvas.finishText(commit: false)
                return
            }
            if canvas.document.selectedAnnotationID != nil {
                canvas.document.selectedAnnotationID = nil
                canvas.refresh()
                return
            }
        }
        end()
    }

    static func shouldHideStudio(for page: StudioPage, showingHistory: Bool = false) -> Bool {
        page == .screenshot && !showingHistory
    }

    static let shutterSound: NSSound? = {
        let url = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif")
        return FileManager.default.fileExists(atPath: url.path) ? NSSound(contentsOf: url, byReference: true) : nil
    }()

    func start(_ mode: CaptureMode, excludeOwnPopups: Bool = false, delayOverride: Int? = nil) {
        startIntent(.standard(mode), captureMode: mode, excludeOwnPopups: excludeOwnPopups, delayOverride: delayOverride)
    }

    func startScrollCapture(excludeOwnPopups: Bool = false, delayOverride: Int? = nil) {
        startIntent(.scroll, captureMode: .area, excludeOwnPopups: excludeOwnPopups, delayOverride: delayOverride)
    }

    func startOCRCapture(excludeOwnPopups: Bool = false, delayOverride: Int? = nil) {
        startIntent(.ocr, captureMode: .area, excludeOwnPopups: excludeOwnPopups, delayOverride: delayOverride)
    }

    func startRecordArea(config: RecordingConfig, display: SCDisplay?) {
        startIntent(.recordArea(config, display), captureMode: .area, excludeOwnPopups: true, delayOverride: 0)
    }

    func capturePreviousArea() {
        guard !active else { focus(); return }
        guard let area = owner.state.lastCaptureArea else {
            owner.notice("No previous area")
            return
        }
        guard owner.requestAccess() else { return }
        currentIntent = .standard(.area)
        rememberFocus(hideStudio: Self.shouldHideStudio(for: owner.state.page, showingHistory: owner.state.showingHistory))
        let functions = owner.state.functions
        let excludedWindowIDs = currentExcludedWindowIDs()
        owner.state.working = true
        let id = activeID
        loading = Task {
            do {
                let (image, scale) = try await DesktopCapture.regionSnapshot(
                    in: area.rect,
                    displayID: area.displayID,
                    includeCursor: functions.includeCursor,
                    excludedWindowIDs: excludedWindowIDs,
                    hideDesktopIcons: functions.hideDesktopIcons,
                    cleanWallpaper: functions.cleanWallpaper
                )
                guard activeID == id, !Task.isCancelled else { return }
                finishLoading()
                playShutterSound()
                presentCapturedImage(image, title: "Previous Area", logicalScale: scale)
            } catch {
                guard activeID == id, !Task.isCancelled else { return }
                finishLoading()
                end()
                owner.showError("Capture failed", error: error)
            }
        }
    }

    func startIntent(_ intent: SessionIntent, captureMode: CaptureMode, excludeOwnPopups: Bool, delayOverride: Int?) {
        guard !active else { focus(); return }
        guard owner.requestAccess() else { return }

        let delay = delayOverride ?? owner.state.functions.captureDelay.rawValue
        if delay > 0 {
            let id = activeID
            let countdown = CountdownOverlay()
            activeCountdown = countdown
            countdownTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let completed = await countdown.run(seconds: delay)
                guard self.activeID == id else { return }
                self.countdownTask = nil
                self.activeCountdown = nil
                guard completed else {
                    self.syncEscapeHotKey()
                    return
                }
                self.beginCaptureOverlay(intent, captureMode: captureMode, excludeOwnPopups: excludeOwnPopups)
            }
            syncEscapeHotKey()
            return
        }
        beginCaptureOverlay(intent, captureMode: captureMode, excludeOwnPopups: excludeOwnPopups)
    }

    func beginCaptureOverlay(_ intent: SessionIntent, captureMode: CaptureMode, excludeOwnPopups: Bool) {
        currentIntent = intent
        let pointer = NSScreen.underPointer?.displayID
        let isRecordArea: Bool
        if case .recordArea = intent {
            isRecordArea = true
            rememberFocus(hideStudio: true, hideOwnApp: true)
        } else {
            isRecordArea = false
            rememberFocus(hideStudio: Self.shouldHideStudio(for: owner.state.page, showingHistory: owner.state.showingHistory))
        }
        let excludedWindowIDs = currentExcludedWindowIDs()
        let id = activeID
        let functions = owner.state.functions
        let autoDetect = captureMode == .area && functions.autoDetectSnip && {
            switch intent {
            case .standard, .recordArea: return true
            case .scroll, .ocr: return false
            }
        }()
        owner.state.working = true

        loading = Task {
            if isRecordArea {
                CATransaction.flush()
                try? await Task.sleep(for: .milliseconds(50))
                guard activeID == id, !Task.isCancelled else { return }
            }
            do {
                let (frames, candidates) = try await DesktopCapture.frames(
                    mode: captureMode,
                    pointerID: pointer,
                    includeCursor: functions.includeCursor,
                    collectTargets: autoDetect,
                    excludedWindowIDs: excludedWindowIDs,
                    excludeOwnPopups: excludeOwnPopups,
                    hideDesktopIcons: functions.hideDesktopIcons,
                    cleanWallpaper: functions.cleanWallpaper
                )
                guard activeID == id, !Task.isCancelled else { return }

                self.candidates = candidates
                for frame in frames {
                    let doc = MarkupDocument(source: frame.image, logicalScale: frame.scale)
                    if captureMode == .display { doc.selection = doc.bounds }
                    let canvas = EditorCanvas(
                        document: doc,
                        presentation: .display,
                        targets: (captureMode == .window || autoDetect) ? frame.targets : nil,
                        autoDetect: autoDetect,
                        functions: functions,
                        shortcuts: owner.state.shortcuts
                    )
                    canvas.isRecordingSelection = isRecordArea
                    if isRecordArea { canvas.refresh() }
                    let window = EditorWindow(contentRect: frame.screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
                    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                    window.hasShadow = false
                    window.animationBehavior = .none
                    configure(window, canvas: canvas)
                    if let dID = frame.screen.displayID {
                        // Map AppKit screen origin to SCDisplay top-left coordinates
                        let mainMaxY = NSScreen.screens.first { $0.frame.origin == .zero }?.frame.maxY
                            ?? NSScreen.screens.first?.frame.maxY ?? frame.screen.frame.maxY
                        let displayOrigin = CGPoint(x: frame.screen.frame.minX, y: mainMaxY - frame.screen.frame.maxY)
                        windowDisplayMeta[window] = (dID, displayOrigin, frame.scale)
                    }
                    window.setFrame(frame.screen.frame, display: true)
                }
                finishLoading()
                NSApp.activate(ignoringOtherApps: true)
                for window in windows {
                    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                        window.alphaValue = 0
                        window.orderFrontRegardless()
                        NSAnimationContext.runAnimationGroup({ ctx in
                            ctx.duration = 0.14
                            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                            window.animator().alphaValue = 1
                        }, completionHandler: nil)
                    } else {
                        window.orderFrontRegardless()
                    }
                }
                let first = windows.first { $0.screen?.displayID == pointer } ?? windows.first
                first?.makeKeyAndOrderFront(nil)
                first?.makeFirstResponder(first?.contentView)
                for window in windows {
                    (window.contentView as? EditorCanvas)?.syncPointerFromWindowIfNeeded()
                }
                syncEscapeHotKey()
            } catch is CancellationError {
                guard activeID == id else { return }
                end()
            } catch {
                guard activeID == id, !Task.isCancelled else { return }
                end()
                owner.showError("Capture failed", error: error)
            }
        }
        syncEscapeHotKey()
    }

    func presentCapturedImage(_ image: CGImage, title: String, selection: CGRect? = nil, logicalScale: CGFloat = 1) {
        if owner.state.functions.quickAccessOverlay {
            end()
            owner.quickAccess.present(image, title: title, logicalScale: logicalScale)
        } else {
            openEditor(image, title: title, selection: selection, logicalScale: logicalScale)
        }
    }

    func executeQuick(_ action: EditorAction, image: CGImage, logicalScale: CGFloat = 1) async throws {
        let state = owner.state
        let folder = state.folder
        let format = state.format
        let quality = state.functions.exportQuality.value
        let prefix = state.functions.filenamePrefix
        let alsoCopy = state.functions.copyOnSave

        if action == .copy || action == .copyAndSave || (action == .save && alsoCopy) {
            let payload = try await CaptureClipboard.prepare(image)
            try CaptureClipboard.write(payload)
        }
        if action == .save || action == .copyAndSave {
            let url = try await ImageFile.quickSave(image, to: folder, format: format, quality: quality, prefix: prefix)
            state.record(url, image: image)
        }
        end()
        switch action {
        case .copy: owner.notice("Copied")
        case .save: owner.notice(alsoCopy ? "Saved & Copied" : "Saved")
        case .copyAndSave: owner.notice("Copied & Saved")
        case .pin: owner.pinImage(image, logicalScale: logicalScale)
        default: break
        }
    }

    func currentExcludedWindowIDs() -> Set<CGWindowID> {
        var excluded = Set(windows.compactMap { $0.windowNumber > 0 ? CGWindowID($0.windowNumber) : nil })
        if hidStudio, let studio = owner.studioWindow, studio.windowNumber > 0 {
            excluded.insert(CGWindowID(studio.windowNumber))
        }
        for win in hidOwnWindows where win.windowNumber > 0 {
            excluded.insert(CGWindowID(win.windowNumber))
        }
        return excluded
    }

    func rememberFocus(hideStudio: Bool, hideOwnApp: Bool = false) {
        activeID = UUID()
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        } else {
            previousApp = owner.lastExternalApp
        }
        wasVisible = owner.studioWindow?.isVisible == true && owner.studioWindow?.isMiniaturized == false
        returnToStudio = wasVisible && NSApp.isActive
        hidStudio = wasVisible && hideStudio
        if hidStudio { owner.studioWindow?.orderOut(nil) }
        hidOwnWindows.removeAll()
        if hideOwnApp {
            let ownOverlaySet = Set(windows.map(ObjectIdentifier.init))
            for win in owner.appWindowsForRecordingHide() {
                guard win !== owner.studioWindow,
                      !ownOverlaySet.contains(ObjectIdentifier(win)),
                      win.isVisible, !win.isMiniaturized else { continue }
                hidOwnWindows.append(win)
                win.orderOut(nil)
            }
        }
    }

    func edit(_ image: CGImage, title: String, selection: CGRect? = nil, logicalScale: CGFloat = 1) {
        guard !active else { focus(); return }
        currentIntent = .standard(.area)
        rememberFocus(hideStudio: true)
        openEditor(image, title: title, selection: selection, logicalScale: logicalScale)
    }

    func openEditor(_ image: CGImage, title: String, selection: CGRect? = nil, logicalScale: CGFloat = 1) {
        let doc = MarkupDocument(source: image, logicalScale: logicalScale)
        doc.selection = selection ?? doc.bounds
        let canvas = EditorCanvas(
            document: doc, presentation: .fitted,
            functions: owner.state.functions, shortcuts: owner.state.shortcuts
        )
        let visible = NSScreen.underPointer?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let imgW = CGFloat(image.width) / max(1, logicalScale)
        let imgH = CGFloat(image.height) / max(1, logicalScale)
        let minWidth = max(500, canvas.tools.actions.frame.width + 24)
        let minHeight = max(min(390, visible.height * 0.84), min(visible.height * 0.84, canvas.tools.marks.frame.height + 28))
        let w = max(minWidth, min(1040, visible.width * 0.88, max(540, imgW + 112)))
        let h = max(minHeight, min(720, visible.height * 0.84, max(420, imgH + 104)))
        let rect = CGRect(x: visible.midX - w / 2, y: visible.midY - h / 2, width: w, height: h)
        let window = EditorWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        window.title = title
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar(identifier: "StillframeEditorToolbar")
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.minSize = NSSize(width: minWidth, height: minHeight)
        window.isOpaque = false
        configure(window, canvas: canvas)
        NSApp.activate(ignoringOtherApps: true)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.alphaValue = 0
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(canvas)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        } else {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(canvas)
        }
        syncEscapeHotKey()
    }

    func configure(_ window: EditorWindow, canvas: EditorCanvas) {
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.contentView = canvas
        window.delegate = self
        canvas.onAction = { [weak self] view, action in self?.perform(action, canvas: view) }
        canvas.onSelection = { [weak self] view in self?.handleCanvasSelection(view) }
        canvas.onWindow = { [weak self] id in self?.selectWindow(id) }
        windows.append(window)
    }

    func handleCanvasSelection(_ view: EditorCanvas) {
        guard let window = view.window, let crop = view.document.selection else {
            keepOnly(view.window)
            return
        }
        if case .standard = currentIntent, let meta = windowDisplayMeta[window] {
            let ptRect = CGRect(
                x: meta.origin.x + crop.minX / meta.scale,
                y: meta.origin.y + crop.minY / meta.scale,
                width: crop.width / meta.scale,
                height: crop.height / meta.scale
            )
            owner.state.rememberArea(ptRect, displayID: meta.displayID)
        }

        switch currentIntent {
        case let .recordArea(config, preferredDisplay):
            guard let meta = windowDisplayMeta[window] else {
                end()
                return
            }
            let isFullDisplay = crop.integral == view.document.bounds.integral
            let globalArea = CGRect(
                x: meta.origin.x + crop.minX / meta.scale,
                y: meta.origin.y + crop.minY / meta.scale,
                width: crop.width / meta.scale,
                height: crop.height / meta.scale
            ).integral
            end(restoreApp: false)
            if isFullDisplay {
                var displayConfig = config
                displayConfig.sourceKind = .display
                owner.beginDisplayRecording(config: displayConfig, displayID: meta.displayID, fallbackDisplay: preferredDisplay)
            } else {
                var areaConfig = config
                areaConfig.sourceKind = .area
                owner.beginAreaRecording(config: areaConfig, displayID: meta.displayID, fallbackDisplay: preferredDisplay, areaRect: globalArea)
            }
        case .ocr:
            keepOnly(view.window)
            let snapshot = view.document.snapshot
            let id = activeID
            exporting = true
            view.busyText = "Recognizing"
            Task {
                defer {
                    if activeID == id {
                        exporting = false
                        view.busyText = nil
                    }
                }
                do {
                    let img = try await snapshot.renderForExport(downscaleTo1x: false)
                    guard activeID == id, !Task.isCancelled else { return }
                    let result = try await TextRecognition.recognize(img)
                    guard activeID == id, !Task.isCancelled else { return }
                    let text = result.preferredCopyString
                    end()
                    if text.isEmpty {
                        owner.notice("No text found")
                    } else {
                        try CaptureClipboard.writeText(text)
                        owner.notice("Copied \(text.count) chars")
                    }
                } catch {
                    guard activeID == id, !Task.isCancelled else { return }
                    end()
                    owner.showError("Text recognition failed", error: error)
                }
            }
        case .scroll:
            guard let meta = windowDisplayMeta[window], let screen = window.screen ?? NSScreen.underPointer else {
                end()
                return
            }
            let displayRegion = CGRect(
                x: crop.minX / meta.scale,
                y: crop.minY / meta.scale,
                width: crop.width / meta.scale,
                height: crop.height / meta.scale
            )
            keepOnly(nil)
            self.scrollSession = ScrollCaptureSession(
                screen: screen,
                displayID: meta.displayID,
                displayOrigin: meta.origin,
                displayRegion: displayRegion,
                hideDesktopIcons: owner.state.functions.hideDesktopIcons,
                cleanWallpaper: owner.state.functions.cleanWallpaper
            ) { [weak self] stitched in
                guard let self else { return }
                self.scrollSession = nil
                self.syncEscapeHotKey()
                guard let stitched else {
                    self.end()
                    return
                }
                self.playShutterSound()
                self.presentCapturedImage(stitched, title: "Scrolling Capture", logicalScale: meta.scale)
            }
            syncEscapeHotKey()
        case .standard:
            keepOnly(view.window)
            if owner.state.functions.quickAccessOverlay, view.presentation == .display {
                let id = activeID
                let snapshot = view.document.snapshot
                let downscale = owner.state.functions.downscaleTo1x
                let targetScale = downscale ? 1 : view.document.logicalScale
                exporting = true
                Task {
                    do {
                        let img = try await snapshot.renderForExport(downscaleTo1x: downscale)
                        guard activeID == id, !Task.isCancelled else { return }
                        exporting = false
                        playShutterSound()
                        presentCapturedImage(img, title: "Capture", logicalScale: targetScale)
                    } catch {
                        guard activeID == id, !Task.isCancelled else { return }
                        exporting = false
                        end()
                        owner.showError("Capture failed", error: error)
                    }
                }
            }
        }
    }

    func selectWindow(_ windowID: CGWindowID) {
        guard loading == nil, let target = candidates[windowID] else { return }
        if case let .recordArea(config, _) = currentIntent {
            var windowConfig = config
            windowConfig.sourceKind = .window
            end(restoreApp: false)
            owner.beginWindowRecording(config: windowConfig, window: target)
            return
        }
        let id = activeID
        let functions = owner.state.functions
        loading = Task {
            do {
                let (image, scale) = try await DesktopCapture.windowCapture(
                    target, includeCursor: functions.includeCursor, windowShadow: functions.windowShadow
                )
                guard activeID == id, !Task.isCancelled else { return }
                playShutterSound()
                keepOnly(nil)
                presentCapturedImage(image, title: target.title ?? target.owningApplication?.applicationName ?? "Window", logicalScale: scale)
                finishLoading()
            } catch {
                guard activeID == id, !Task.isCancelled else { return }
                finishLoading()
                if windows.isEmpty {
                    end()
                    owner.showError("Window capture failed", error: error)
                } else {
                    alertOverEditor("Window capture failed", detail: error.localizedDescription)
                }
            }
        }
    }

    func finishLoading() { loading = nil; owner.state.working = false }

    func keepOnly(_ window: NSWindow?) {
        let removed = windows.filter { $0 !== window }
        windows.removeAll { $0 !== window }
        for old in removed {
            windowDisplayMeta.removeValue(forKey: old)
            old.delegate = nil
            old.orderOut(nil)
            old.contentView = nil
            old.close()
        }
        candidates.removeAll()
    }

    func focus() {
        if let countdown = activeCountdown {
            countdown.bringToFront()
            return
        }
        if let scrollSession {
            scrollSession.bringToFront()
            return
        }
        guard let window = windows.first else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func end(restoreApp: Bool = true) {
        activeID = UUID()
        exporting = false
        loading?.cancel(); loading = nil
        countdownTask?.cancel(); countdownTask = nil
        let countdown = activeCountdown; activeCountdown = nil; countdown?.cancel()
        let scroll = scrollSession; scrollSession = nil; scroll?.cancel()
        upload?.cancel(); upload = nil
        owner.state.working = false
        if NSColorPanel.sharedColorPanelExists {
            NSColorPanel.shared.setTarget(nil)
            NSColorPanel.shared.orderOut(nil)
        }
        windowDisplayMeta.removeAll()
        keepOnly(nil)
        EffectCache.shared.clear()
        picker = nil
        syncEscapeHotKey()
        let shouldRestoreStudio = restoreApp && hidStudio
        let shouldReturnToStudio = restoreApp && returnToStudio
        let windowsToRestore = restoreApp ? hidOwnWindows : []
        wasVisible = false
        hidStudio = false
        hidOwnWindows.removeAll()
        returnToStudio = false
        if shouldRestoreStudio {
            if shouldReturnToStudio { owner.showStudio() }
            else { owner.studioWindow?.orderBack(nil) }
        } else if shouldReturnToStudio {
            owner.showStudio()
        }
        for win in windowsToRestore {
            if shouldReturnToStudio { win.makeKeyAndOrderFront(nil) }
            else { win.orderBack(nil) }
        }
        if restoreApp, !shouldReturnToStudio, let previousApp, previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp.activate(options: [])
        }
        previousApp = nil
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !exporting { end() }
        return false
    }

    func suspend() {
        escapeHotKey.disarm()
        for window in windows { window.orderOut(nil) }
    }
    func resume() {
        for window in windows { window.orderFront(nil) }
        focus()
        syncEscapeHotKey()
    }
    func alertOverEditor(_ title: String, detail: String) {
        suspend(); owner.alert(title, detail: detail); resume()
    }

    func perform(_ action: EditorAction, canvas: EditorCanvas) {
        if action == .cancel { cancelFromEscape(); return }
        guard !exporting else { return }
        if upload != nil { return }

        if action == .autoRedact {
            let id = activeID
            exporting = true
            canvas.busyText = "Scanning"
            let doc = canvas.document
            Task {
                defer {
                    if activeID == id { exporting = false; canvas.busyText = nil }
                }
                do {
                    let boxes = try await TextRecognition.sensitiveBoxes(in: doc.source, within: doc.selection)
                    guard activeID == id, !Task.isCancelled else { return }
                    if boxes.isEmpty {
                        canvas.showTransientHUD("No sensitive text found")
                        owner.notice("No sensitive text found")
                    } else {
                        for box in boxes {
                            let maskWidth = max(3, min(8, box.height * 0.28))
                            doc.append(Annotation(
                                tool: .redact,
                                points: [box.origin, CGPoint(x: box.maxX, y: box.maxY)],
                                ink: canvas.ink,
                                width: maskWidth
                            ))
                        }
                        canvas.setTool(.select)
                        let msg = "Redacted \(boxes.count) item\(boxes.count == 1 ? "" : "s")"
                        canvas.showTransientHUD(msg)
                        owner.notice(msg)
                    }
                } catch {
                    guard activeID == id, !Task.isCancelled else { return }
                    alertOverEditor("Auto-Redact failed", detail: error.localizedDescription)
                }
            }
            return
        }

        if action == .ocr {
            let id = activeID
            exporting = true
            canvas.busyText = "Recognizing"
            let rawSnapshot = MarkupSnapshot(
                source: canvas.document.source,
                selection: canvas.document.selection,
                annotations: canvas.document.annotations,
                logicalScale: canvas.document.logicalScale,
                backdrop: CanvasBackdrop()
            )
            Task {
                defer {
                    if activeID == id { exporting = false; canvas.busyText = nil }
                }
                do {
                    let image = try await rawSnapshot.renderForExport(downscaleTo1x: false)
                    guard activeID == id, !Task.isCancelled else { return }
                    let result = try await TextRecognition.recognize(image)
                    guard activeID == id, !Task.isCancelled else { return }
                    let text = result.preferredCopyString
                    if text.isEmpty {
                        canvas.showTransientHUD("No text found")
                        owner.notice("No text found")
                    } else {
                        try CaptureClipboard.writeText(text)
                        let flat = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let preview = flat.count > 28 ? String(flat.prefix(28)) : flat
                        let hud = preview.isEmpty ? "Copied \(text.count) chars" : "Copied \(text.count) chars · “\(preview)”"
                        canvas.showTransientHUD(hud, durationSeconds: 2.2)
                        owner.notice("Copied \(text.count) chars")
                    }
                } catch {
                    guard activeID == id, !Task.isCancelled else { return }
                    alertOverEditor("Text recognition failed", detail: error.localizedDescription)
                }
            }
            return
        }

        let snapshot = canvas.document.snapshot
        let downscale = owner.state.functions.downscaleTo1x
        let effectiveScale = downscale ? 1 : canvas.document.logicalScale
        let id = activeID
        exporting = true
        let quick = [.copy, .save, .copyAndSave, .pin].contains(action)
        canvas.busyText = quick ? "Exporting" : "Preparing"
        Task {
            defer {
                if activeID == id {
                    exporting = false
                    if upload == nil { canvas.busyText = nil }
                }
            }
            do {
                let image = try await snapshot.renderForExport(downscaleTo1x: downscale)
                guard activeID == id, !Task.isCancelled else { return }
                if quick {
                    playShutterSound()
                    try await executeQuick(action, image: image, logicalScale: effectiveScale)
                    return
                }
                switch action {
                case .stitch:
                    try await stitchMoreImages(base: image, logicalScale: effectiveScale)
                case .saveAs:
                    try await saveAs(image)
                case .share:
                    let picker = NSSharingServicePicker(items: [NSImage(cgImage: image, size: .zero)])
                    picker.delegate = self
                    self.picker = picker
                    let anchor = canvas.tools.shareButton ?? canvas.tools.actions
                    picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: EditorTools.preferredPopoverEdge(for: anchor))
                case .printImage:
                    printImage(image)
                case .link, .search:
                    shareLink(image, search: action == .search, canvas: canvas)
                case .webEdit:
                    suspend()
                    if owner.confirm("Open in Photopea?", detail: "Opens the image in Photopea.", button: "Open") {
                        end()
                        owner.openWebEditor(image)
                    } else { resume() }
                case .copy, .save, .copyAndSave, .pin, .ocr, .backdrop, .autoRedact, .cancel:
                    break
                }
            } catch {
                guard activeID == id, !Task.isCancelled else { return }
                alertOverEditor("Export failed", detail: error.localizedDescription)
            }
        }
    }

}
