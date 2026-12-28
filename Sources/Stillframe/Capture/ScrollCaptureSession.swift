import AppKit

/// Serialize image processing away from the main actor, including the last in-flight frame.
private actor ScrollWorker {
    private let stitcher = ScrollStitcher()

    func append(_ image: CGImage) -> (count: Int, height: Int)? {
        autoreleasepool {
            guard stitcher.append(image) else { return nil }
            return (stitcher.frameCount, stitcher.totalHeight)
        }
    }

    func finish() -> CGImage? { stitcher.finish() }
}

/// Guides the user through live scrolling capture inside a chosen display region.
@MainActor final class ScrollCaptureSession {
    private final class BorderPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private let displayID: CGDirectDisplayID
    private let displayOrigin: CGPoint
    private let regionInDisplay: CGRect
    private let hideDesktopIcons: Bool
    private let cleanWallpaper: Bool
    private let onComplete: (CGImage?) -> Void

    private var borderPanel: BorderPanel?
    private var hudPanel: NSPanel?
    private var statusLabel: NSTextField?
    private var autoScrollButton: ToolButton?
    private var pollTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private let escapeHotKey = EscapeHotKey()
    private let worker = ScrollWorker()
    private var completionTask: Task<Void, Never>?
    private var autoScrolling = false
    private var finished = false

    init(
        screen: NSScreen,
        displayID: CGDirectDisplayID,
        displayOrigin: CGPoint = .zero,
        displayRegion: CGRect,
        hideDesktopIcons: Bool = false,
        cleanWallpaper: Bool = false,
        onComplete: @escaping (CGImage?) -> Void
    ) {
        self.displayID = displayID
        self.displayOrigin = displayOrigin
        self.regionInDisplay = displayRegion
        self.hideDesktopIcons = hideDesktopIcons
        self.cleanWallpaper = cleanWallpaper
        self.onComplete = onComplete
        setupOverlay(on: screen)
        startPolling()
    }

    var windowIDs: Set<CGWindowID> {
        var ids: Set<CGWindowID> = []
        if let b = borderPanel, b.windowNumber > 0 { ids.insert(CGWindowID(b.windowNumber)) }
        if let h = hudPanel, h.windowNumber > 0 { ids.insert(CGWindowID(h.windowNumber)) }
        return ids
    }

    func bringToFront() {
        borderPanel?.orderFrontRegardless()
        hudPanel?.orderFrontRegardless()
    }

    func cancel() {
        completionTask?.cancel()
        completionTask = nil
        guard !finished else { return }
        finished = true
        cleanup()
        onComplete(nil)
    }

    func finish() {
        guard !finished else { return }
        finished = true
        cleanup()
        completionTask = Task { [weak self, worker] in
            let result = await worker.finish()
            guard !Task.isCancelled else { return }
            self?.onComplete(result)
        }
    }

    private func setupOverlay(on screen: NSScreen) {
        let screenFrame = screen.frame
        let appKitRect = CGRect(
            x: screenFrame.minX + regionInDisplay.minX,
            y: screenFrame.maxY - regionInDisplay.maxY,
            width: regionInDisplay.width,
            height: regionInDisplay.height
        )
        let borderFrame = appKitRect.insetBy(dx: -3, dy: -3)
        let border = BorderPanel(
            contentRect: borderFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        border.level = .floating
        border.isOpaque = false
        border.backgroundColor = .clear
        border.ignoresMouseEvents = true
        border.hasShadow = false
        border.isReleasedWhenClosed = false
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let box = NSView(frame: CGRect(origin: .zero, size: borderFrame.size))
        box.wantsLayer = true
        box.layer?.borderWidth = 2
        box.layer?.borderColor = NSColor.controlAccentColor.cgColor
        box.layer?.cornerRadius = 8
        border.contentView = box
        border.orderFrontRegardless()
        borderPanel = border

        let hudSize = CGSize(width: 312, height: 42)
        let hudY = appKitRect.minY - hudSize.height - 10 >= screen.visibleFrame.minY
            ? appKitRect.minY - hudSize.height - 10
            : min(screen.visibleFrame.maxY - hudSize.height - 8, appKitRect.maxY + 10)
        let hudX = min(max(screen.visibleFrame.minX + 8, appKitRect.midX - hudSize.width / 2),
                       screen.visibleFrame.maxX - hudSize.width - 8)
        let hud = NSPanel(
            contentRect: CGRect(x: hudX, y: hudY, width: hudSize.width, height: hudSize.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hud.level = .floating
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.hasShadow = true
        hud.isReleasedWhenClosed = false
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        applyConfiguredAppearance(to: hud)
        let host = FlippedHostView(frame: CGRect(origin: .zero, size: hudSize))
        let label = NSTextField(labelWithString: "Scroll inside frame")
        label.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .labelColor
        label.frame = CGRect(x: 16, y: 13, width: 152, height: 16)
        host.addSubview(label)
        statusLabel = label

        let autoBtn = ToolButton("Auto-Scroll", symbol: "arrow.down.circle") { [weak self] in
            self?.toggleAutoScroll()
        }
        autoBtn.frame = CGRect(x: 172, y: 7, width: 28, height: 28)
        host.addSubview(autoBtn)
        autoScrollButton = autoBtn

        let doneBtn = ToolButton("Done (Return)", symbol: "checkmark", label: "Done") { [weak self] in
            self?.finish()
        }
        doneBtn.accent = true
        doneBtn.frame = CGRect(x: 204, y: 7, width: 70, height: 28)
        host.addSubview(doneBtn)

        let cancelBtn = ToolButton("Cancel (Esc)", symbol: "xmark") { [weak self] in
            self?.cancel()
        }
        cancelBtn.frame = CGRect(x: 278, y: 7, width: 28, height: 28)
        host.addSubview(cancelBtn)

        hud.contentView = makeAdaptiveOverlaySurface(
            frame: CGRect(origin: .zero, size: hudSize),
            cornerRadius: hudSize.height / 2,
            interactive: true,
            for: hud.effectiveAppearance,
            content: host
        )
        hud.orderFrontRegardless()
        hudPanel = hud

        escapeHotKey.arm { [weak self] in self?.cancel() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.cancel(); return nil }
            if event.keyCode == 36 || event.keyCode == 76 { self?.finish(); return nil }
            return event
        }
    }

    private func toggleAutoScroll() {
        if !autoScrolling && !AXIsProcessTrusted() {
            statusLabel?.stringValue = "Accessibility required"
            return
        }
        autoScrolling.toggle()
        autoScrollButton?.active = autoScrolling
    }

    private func startPolling() {
        pollTask = Task { @MainActor [weak self] in
            var stalePolls = 0
            var cachedTarget: DesktopCapture.DisplayCaptureTarget?
            var lastExcluded: Set<CGWindowID> = []
            var lastRefresh: ContinuousClock.Instant?
            let clock = ContinuousClock()
            let refreshInterval = Duration.seconds(2)

            while !Task.isCancelled {
                guard let self, !self.finished else { return }
                let excluded = self.windowIDs
                let globalRect = CGRect(
                    x: self.displayOrigin.x + self.regionInDisplay.minX,
                    y: self.displayOrigin.y + self.regionInDisplay.minY,
                    width: self.regionInDisplay.width,
                    height: self.regionInDisplay.height
                )
                do {
                    let now = clock.now
                    let needsRefresh = cachedTarget == nil
                        || excluded != lastExcluded
                        || lastRefresh.map { $0.duration(to: now) >= refreshInterval } != false
                    let target: DesktopCapture.DisplayCaptureTarget
                    if needsRefresh {
                        target = try await DesktopCapture.makeDisplayFilter(
                            for: globalRect,
                            displayID: self.displayID,
                            excludedWindowIDs: excluded,
                            hideDesktopIcons: self.hideDesktopIcons,
                            cleanWallpaper: self.cleanWallpaper
                        )
                        cachedTarget = target
                        lastExcluded = excluded
                        lastRefresh = now
                    } else {
                        target = cachedTarget!
                    }
                    guard !self.finished, !Task.isCancelled else { return }
                    let snap = try await DesktopCapture.captureRegion(
                        in: globalRect,
                        using: target,
                        includeCursor: false,
                        cleanWallpaper: self.cleanWallpaper
                    )
                    guard !self.finished, !Task.isCancelled else { return }
                    let progress = await self.worker.append(snap.0)
                    guard !self.finished, !Task.isCancelled else { return }
                    if let progress {
                        stalePolls = 0
                        let count = progress.count
                        self.statusLabel?.stringValue = "\(count) frame\(count == 1 ? "" : "s") · \(progress.height)px"
                    } else if self.autoScrolling {
                        stalePolls += 1
                        if stalePolls >= 10 {
                            self.autoScrolling = false
                            self.autoScrollButton?.active = false
                        }
                    }
                } catch {
                    guard !self.finished, !Task.isCancelled else { return }
                    cachedTarget = nil
                    lastRefresh = nil
                    self.autoScrolling = false
                    self.autoScrollButton?.active = false
                    self.statusLabel?.stringValue = "Capture paused"
                }
                if self.autoScrolling && !self.finished && !Task.isCancelled {
                    self.emitScrollStep()
                }
                try? await Task.sleep(nanoseconds: 140_000_000)
            }
        }
    }

    private func emitScrollStep() {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: -80,
            wheel2: 0,
            wheel3: 0
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    private func cleanup() {
        autoScrolling = false
        autoScrollButton?.active = false
        pollTask?.cancel()
        pollTask = nil
        escapeHotKey.disarm()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        borderPanel?.orderOut(nil)
        borderPanel?.contentView = nil
        borderPanel = nil
        hudPanel?.orderOut(nil)
        hudPanel?.contentView = nil
        hudPanel = nil
    }
}
