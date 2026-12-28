import AppKit

/// Displays a floating Liquid Glass countdown pill before launching a delayed capture.
@MainActor final class CountdownOverlay {
    private var panel: NSPanel?
    private var sleepTask: Task<Void, Never>?
    private var cancelled = false
    private let escapeHotKey = EscapeHotKey()

    func bringToFront() {
        panel?.orderFrontRegardless()
    }

    func run(seconds: Int, labelPrefix: String = "Capture") async -> Bool {
        guard seconds > 0 else { return true }
        cancelled = false
        let screen = NSScreen.underPointer?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let size = CGSize(width: 192, height: 52)
        let frame = CGRect(
            x: screen.midX - size.width / 2,
            y: screen.maxY - size.height - 36,
            width: size.width,
            height: size.height
        )

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false

        applyConfiguredAppearance(to: panel)
        let container = FlippedHostView(frame: CGRect(origin: .zero, size: size))
        let label = NSTextField(labelWithString: "\(labelPrefix) in \(seconds)s")
        label.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
        label.textColor = .labelColor
        label.frame = CGRect(x: 18, y: 17, width: 128, height: 18)
        container.addSubview(label)

        let cancelBtn = ToolButton("Cancel (Esc)", symbol: "xmark") { [weak self] in
            self?.cancel()
        }
        cancelBtn.frame = CGRect(x: 152, y: 12, width: 28, height: 28)
        container.addSubview(cancelBtn)

        panel.contentView = makeAdaptiveOverlaySurface(
            frame: CGRect(origin: .zero, size: size),
            cornerRadius: size.height / 2,
            interactive: true,
            for: panel.effectiveAppearance,
            content: container
        )
        panel.orderFrontRegardless()
        self.panel = panel

        escapeHotKey.arm { [weak self] in self?.cancel() }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.cancel()
                return nil
            }
            return event
        }

        for remaining in stride(from: seconds, through: 1, by: -1) {
            if cancelled || Task.isCancelled { break }
            label.stringValue = "\(labelPrefix) in \(remaining)s"
            let waiter = Task<Void, Never> { try? await Task.sleep(nanoseconds: 1_000_000_000); return }
            sleepTask = waiter
            await waiter.value
            sleepTask = nil
        }

        if let monitor { NSEvent.removeMonitor(monitor) }
        escapeHotKey.disarm()
        dismiss()
        return !cancelled && !Task.isCancelled
    }

    func cancel() {
        cancelled = true
        escapeHotKey.disarm()
        sleepTask?.cancel()
        sleepTask = nil
        dismiss()
    }

    private func dismiss() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}
