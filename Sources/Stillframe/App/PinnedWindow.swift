import AppKit

/// Floating always-on-top pinned screenshot panel with scroll resize, opacity cycling, drag-out, and quick actions.
@MainActor final class PinnedWindow: NSPanel {
    private let image: CGImage
    private let logicalScale: CGFloat
    private let imageAspectRatio: CGFloat
    private let onCopy: (CGImage) -> Void
    private let onSave: (CGImage) -> Void
    private let onEdit: ((CGImage, CGFloat) -> Void)?
    private let onCloseWindow: (PinnedWindow) -> Void
    private var controls: NSView!
    private var opacityLevel: CGFloat = 1.0
    private var opacityButton: ToolButton?
    private var isClosing = false

    override var canBecomeKey: Bool { true }

    init(
        image: CGImage,
        logicalScale: CGFloat? = nil,
        onCopy: @escaping (CGImage) -> Void,
        onSave: @escaping (CGImage) -> Void,
        onEdit: ((CGImage, CGFloat) -> Void)? = nil,
        onClose: @escaping (PinnedWindow) -> Void
    ) {
        let resolvedScale = max(1, logicalScale ?? (NSScreen.underPointer?.backingScaleFactor ?? 2))
        self.image = image
        self.logicalScale = resolvedScale
        self.imageAspectRatio = max(0.1, CGFloat(image.width) / max(1, CGFloat(image.height)))
        self.onCopy = onCopy
        self.onSave = onSave
        self.onEdit = onEdit
        self.onCloseWindow = onClose

        let maxW: CGFloat = 520
        let maxH: CGFloat = 420
        var w = CGFloat(image.width) / resolvedScale
        var h = CGFloat(image.height) / resolvedScale
        let downRatio = min(1, min(maxW / max(1, w), maxH / max(1, h)))
        w = (w * downRatio).rounded()
        h = (h * downRatio).rounded()
        if w < 80 {
            w = 80
            h = max(48, (w / self.imageAspectRatio).rounded())
        }
        let screen = NSScreen.underPointer?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let origin = CGPoint(x: screen.midX - w / 2, y: screen.midY - h / 2)

        super.init(contentRect: CGRect(origin: origin, size: CGSize(width: w, height: h)),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        setupContent(size: CGSize(width: w, height: h))
    }

    private func setupContent(size: CGSize) {
        let root = PinnedContentView(frame: CGRect(origin: .zero, size: size))
        root.wantsLayer = true
        root.layer?.cornerRadius = 14
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = 0.75
        root.syncAppearance()

        let imageLayer = CALayer()
        imageLayer.frame = root.bounds
        imageLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        imageLayer.contents = image
        imageLayer.contentsScale = logicalScale
        imageLayer.contentsGravity = .resizeAspect
        root.layer?.addSublayer(imageLayer)

        let hasEdit = onEdit != nil
        let glassWidth: CGFloat = hasEdit ? 162 : 136
        let glass = NSGlassEffectView(frame: CGRect(x: size.width - glassWidth - 8, y: size.height - 34, width: glassWidth, height: 26))
        glass.cornerRadius = 13
        if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
        applyConfiguredAppearance(to: self)
        configureGlassEffectView(glass, for: effectiveAppearance)
        glass.autoresizingMask = [.minXMargin, .minYMargin]

        let barContainer = NSView(frame: glass.frame)
        barContainer.wantsLayer = true
        barContainer.layer?.cornerRadius = 13
        barContainer.layer?.cornerCurve = .continuous
        barContainer.layer?.masksToBounds = true
        barContainer.autoresizingMask = [.minXMargin, .minYMargin]
        barContainer.alphaValue = 0

        let bar = NSView(frame: barContainer.bounds)
        var x: CGFloat = 5
        let dragGrip = DragGripButton(
            "Drag image",
            symbol: "arrow.up.forward.square",
            previewProvider: { [image] in NSImage(cgImage: image, size: NSSize(width: 56, height: 42)) },
            imageProvider: { [image] in try? ImageStitcher.writeTemporaryDragFile(image) }
        )
        dragGrip.frame = CGRect(x: x, y: 2, width: 22, height: 22)
        bar.addSubview(dragGrip)
        x += 26

        if hasEdit {
            bar.addSubview(miniButton("Edit", symbol: "square.and.pencil", x: x) { [weak self] in self?.editImage() })
            x += 26
        }
        let opBtn = miniButton("Opacity", symbol: "circle.lefthalf.filled", x: x) { [weak self] in self?.cycleOpacity() }
        opacityButton = opBtn
        bar.addSubview(opBtn)
        x += 26

        bar.addSubview(miniButton("Copy", symbol: "doc.on.doc", x: x) { [weak self] in self?.copyImage() })
        x += 26
        bar.addSubview(miniButton("Save", symbol: "arrow.down.to.line", x: x) { [weak self] in self?.saveImage() })
        x += 26
        bar.addSubview(miniButton("Close", symbol: "xmark", x: x) { [weak self] in self?.closePinned() })

        glass.frame = barContainer.bounds
        glass.autoresizingMask = [.width, .height]
        bar.autoresizingMask = [.width, .height]
        glass.contentView = bar
        barContainer.addSubview(glass)
        root.controlsContainer = barContainer
        root.controlsHost = bar
        root.controlsGlass = glass
        root.syncAppearance()
        root.addSubview(barContainer)
        controls = barContainer

        root.onHover = { [weak self] hovering in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
                self?.controls.animator().alphaValue = hovering ? 1 : 0
            }
        }
        root.onScroll = { [weak self] event in
            self?.handleScroll(event)
        }
        contentView = root
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            alphaValue = 0
        }
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        super.makeKeyAndOrderFront(sender)
        guard alphaValue < opacityLevel, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            alphaValue = opacityLevel
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = opacityLevel
        }
    }

    private func miniButton(_ title: String, symbol: String, x: CGFloat, action: @escaping () -> Void) -> ToolButton {
        let button = ToolButton(title, symbol: symbol, action: action)
        button.frame = CGRect(x: x, y: 2, width: 22, height: 22)
        button.layer?.cornerRadius = 11
        return button
    }

    private func handleScroll(_ event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard delta != 0 else { return }
        if event.modifierFlags.contains(.option) {
            let next = min(1.0, max(0.25, opacityLevel + (delta > 0 ? 0.04 : -0.04)))
            opacityLevel = next
            opacityButton?.active = opacityLevel < 0.99
            alphaValue = next
            return
        }
        let scaleStep: CGFloat = delta > 0 ? 1.04 : 0.96
        let current = frame
        let maxFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1400, height: 900)
        let minW: CGFloat = 80
        let maxW = max(minW, maxFrame.width * 0.9)
        let maxH = max(80, maxFrame.height * 0.9)
        var newW = min(maxW, max(minW, (current.width * scaleStep).rounded()))
        var newH = (newW / imageAspectRatio).rounded()
        if newH > maxH {
            newH = maxH
            newW = max(minW, (newH * imageAspectRatio).rounded())
        }
        let nextFrame = CGRect(
            x: current.midX - newW / 2,
            y: current.midY - newH / 2,
            width: newW,
            height: newH
        )
        setFrame(nextFrame, display: true)
    }

    private func cycleOpacity() {
        let steps: [CGFloat] = [1.0, 0.75, 0.50, 0.30]
        let idx = steps.firstIndex(where: { abs($0 - opacityLevel) < 0.08 }) ?? 0
        opacityLevel = steps[(idx + 1) % steps.count]
        opacityButton?.active = opacityLevel < 0.99
        alphaValue = opacityLevel
    }

    private func editImage() { onEdit?(image, logicalScale) }
    private func copyImage() { onCopy(image) }
    private func saveImage() { onSave(image) }

    private func finishClose() {
        orderOut(nil)
        contentView = nil
        onCloseWindow(self)
        close()
    }

    private func closePinned() {
        guard !isClosing else { return }
        isClosing = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { finishClose(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in self?.finishClose() }
        })
    }

    override func cancelOperation(_ sender: Any?) { closePinned() }
}

private final class PinnedContentView: NSView {
    var onHover: ((Bool) -> Void)?
    var onScroll: ((NSEvent) -> Void)?
    weak var controlsContainer: NSView?
    weak var controlsHost: NSView?
    weak var controlsGlass: NSGlassEffectView?
    private var tracking: NSTrackingArea?
    nonisolated(unsafe) private var glassObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        glassObserver = NotificationCenter.default.addObserver(
            forName: GlassKeys.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncAppearance() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let glassObserver { NotificationCenter.default.removeObserver(glassObserver) }
    }

    func syncAppearance() {
        let isSolid = GlassPreference.usesSolidSurface
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
            guard let container = controlsContainer, let host = controlsHost, let glass = controlsGlass else { return }
            configureGlassEffectView(glass, for: effectiveAppearance)
            if isSolid {
                let fill = brandSolidSurface(for: effectiveAppearance)
                let stroke = brandSolidAccent(for: effectiveAppearance, alpha: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.45 : 0.14)
                if glass.superview === container {
                    glass.contentView = nil
                    glass.removeFromSuperview()
                }
                if host.superview !== container {
                    host.frame = container.bounds
                    container.addSubview(host)
                }
                container.layer?.backgroundColor = fill.cgColor
                container.layer?.borderWidth = 0.8
                container.layer?.borderColor = stroke.cgColor
            } else {
                if glass.superview !== container {
                    glass.frame = container.bounds
                    container.addSubview(glass)
                }
                if glass.contentView !== host {
                    host.removeFromSuperview()
                    host.frame = glass.bounds
                    glass.contentView = host
                }
                container.layer?.backgroundColor = nil
                container.layer?.borderWidth = 0
                container.layer?.borderColor = nil
            }
        }
        if let host = controlsHost {
            for button in host.subviews.compactMap({ $0 as? ToolButton }) {
                button.syncSystemAppearance()
            }
            for grip in host.subviews.compactMap({ $0 as? DragGripButton }) {
                grip.syncSystemAppearance()
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func scrollWheel(with event: NSEvent) { onScroll?(event) }
}
