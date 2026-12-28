import AppKit

final class ToolStrip: NSView {
    private struct Entry {
        let view: NSView
        let isDivider: Bool
        let length: CGFloat
    }

    let vertical: Bool
    let columns: Int
    private let glass = NSGlassEffectView()
    private let host = FlippedHostView()
    private let selectionHost = FlippedHostView()
    private let selectionLayer = CALayer()
    private let selectionSheen = CAGradientLayer()
    private weak var selectedButton: ToolButton?
    private var entries: [Entry] = []
    private var offset: CGFloat = 4
    private var gridColumn = 0
    private var fittedMaxHeight: CGFloat?
    nonisolated(unsafe) private var glassObserver: NSObjectProtocol?
    override var isFlipped: Bool { true }

    init(vertical: Bool, columns: Int = 1) {
        self.vertical = vertical
        self.columns = max(1, vertical ? columns : 1)
        super.init(frame: .zero)
        wantsLayer = true
        glass.style = .regular
        glass.cornerRadius = 18
        if #available(macOS 27.0, *) { glass.effectIsInteractive = true }
        glass.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.cornerRadius = 18
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        selectionHost.frame = .zero
        selectionHost.autoresizingMask = [.width, .height]
        selectionHost.wantsLayer = true
        selectionLayer.cornerRadius = 14
        selectionLayer.cornerCurve = .continuous
        selectionLayer.isHidden = true
        selectionSheen.startPoint = CGPoint(x: 0.5, y: 0)
        selectionSheen.endPoint = CGPoint(x: 0.5, y: 1)
        selectionLayer.addSublayer(selectionSheen)
        selectionHost.layer?.addSublayer(selectionLayer)
        host.addSubview(selectionHost)
        syncSystemColors()
        glassObserver = NotificationCenter.default.addObserver(
            forName: GlassKeys.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSystemColors() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let glassObserver { NotificationCenter.default.removeObserver(glassObserver) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncSystemColors()
    }

    private func syncSystemColors() {
        let isSolid = GlassPreference.usesSolidSurface
        let isDark = isDarkAppearance(effectiveAppearance)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let selection = ToolButton.selectionColors(for: effectiveAppearance)
            selectionLayer.backgroundColor = isSolid
                ? brandSolidSelected(for: effectiveAppearance).cgColor
                : selection.fill.cgColor
            selectionLayer.borderWidth = 0.8
            selectionLayer.borderColor = isSolid
                ? brandSolidAccent(for: effectiveAppearance, alpha: isDark ? 0.34 : 0.24).cgColor
                : selection.border.cgColor
            selectionLayer.shadowColor = NSColor.black.cgColor
            selectionLayer.shadowOpacity = isSolid ? (isDark ? 0.16 : 0.08) : selection.shadowOpacity
            selectionLayer.shadowRadius = 3.5
            selectionLayer.shadowOffset = CGSize(width: 0, height: -1)
            selectionSheen.colors = isSolid ? [NSColor.clear.cgColor, NSColor.clear.cgColor] : [
                NSColor.white.withAlphaComponent(isDark ? 0.16 : 0.42).cgColor,
                NSColor.white.withAlphaComponent(0.0).cgColor
            ]
            configureGlassEffectView(glass, for: effectiveAppearance)
            if isSolid {
                let fill = brandSolidSurface(for: effectiveAppearance)
                let stroke = brandSolidAccent(for: effectiveAppearance, alpha: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.45 : 0.14)
                if glass.superview === self {
                    glass.contentView = nil
                    glass.removeFromSuperview()
                }
                if host.superview !== self {
                    addSubview(host)
                    host.autoresizingMask = [.width, .height]
                }
                host.frame = bounds
                host.layer?.backgroundColor = fill.cgColor
                layer?.cornerRadius = 18
                layer?.cornerCurve = .continuous
                layer?.borderWidth = 0.8
                layer?.borderColor = stroke.cgColor
            } else {
                if glass.superview !== self {
                    addSubview(glass, positioned: .below, relativeTo: nil)
                }
                glass.frame = bounds
                glass.isHidden = false
                if glass.contentView !== host {
                    host.removeFromSuperview()
                    host.frame = glass.bounds
                    glass.contentView = host
                }
                host.layer?.backgroundColor = nil
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }
            layer?.backgroundColor = nil

            let dividerColor = isSolid
                ? brandSolidInk(for: effectiveAppearance, alpha: 0.22).cgColor
                : (isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.13)).cgColor
            for view in host.subviews where view !== selectionHost && !(view is ToolButton) && !(view is DragGripButton) {
                view.layer?.backgroundColor = dividerColor
            }
        }
        for button in host.subviews.compactMap({ $0 as? ToolButton }) {
            button.syncSystemAppearance()
        }
        for grip in host.subviews.compactMap({ $0 as? DragGripButton }) {
            grip.syncSystemAppearance()
        }
    }

    func select(_ button: ToolButton?) {
        let changed = selectedButton !== button
        selectedButton = button
        guard let button else {
            selectionLayer.isHidden = true
            return
        }
        let targetFrame = button.frame
        let shouldAnimate = changed && !selectionLayer.isHidden
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && window?.isVisible == true

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionLayer.isHidden = false
        let radius = min(targetFrame.width, targetFrame.height) / 2
        selectionLayer.cornerRadius = radius
        selectionSheen.cornerRadius = radius
        if shouldAnimate {
            let fromPos = selectionLayer.presentation()?.position ?? selectionLayer.position
            let fromBounds = selectionLayer.presentation()?.bounds ?? selectionLayer.bounds
            let toPos = CGPoint(x: targetFrame.midX, y: targetFrame.midY)
            let toBounds = CGRect(origin: .zero, size: targetFrame.size)

            selectionLayer.position = toPos
            selectionLayer.bounds = toBounds
            selectionSheen.frame = toBounds

            let posSpring = CASpringAnimation(keyPath: "position")
            posSpring.fromValue = NSValue(point: fromPos)
            posSpring.toValue = NSValue(point: toPos)
            posSpring.damping = 26
            posSpring.stiffness = 380
            posSpring.duration = posSpring.settlingDuration

            let sizeSpring = CASpringAnimation(keyPath: "bounds")
            sizeSpring.fromValue = NSValue(rect: fromBounds)
            sizeSpring.toValue = NSValue(rect: toBounds)
            sizeSpring.damping = 26
            sizeSpring.stiffness = 380
            sizeSpring.duration = sizeSpring.settlingDuration

            selectionLayer.add(posSpring, forKey: "slidePos")
            selectionLayer.add(sizeSpring, forKey: "slideSize")
        } else {
            selectionLayer.frame = targetFrame
            selectionSheen.frame = selectionLayer.bounds
        }
        CATransaction.commit()
    }

    func add(_ button: NSView, length: CGFloat = 28) {
        entries.append(Entry(view: button, isDivider: false, length: length))
        host.addSubview(button)
        relayoutItems()
    }

    func divider() {
        let divider = NSView()
        divider.wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance(effectiveAppearance)
            divider.layer?.backgroundColor = (isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.13)).cgColor
        }
        entries.append(Entry(view: divider, isDivider: true, length: 1))
        host.addSubview(divider)
        relayoutItems()
    }

    /// Compresses vertical single-column spacing if the enclosing canvas is shorter than natural height.
    func fit(maxHeight: CGFloat) {
        guard vertical, columns == 1 else { return }
        let normalized = maxHeight > 0 ? maxHeight : nil
        guard fittedMaxHeight != normalized else { return }
        fittedMaxHeight = normalized
        relayoutItems()
    }

    // Swallow stray clicks on inter-button gaps, dividers, and capsule margins so events never pass through to the canvas.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point) { return hit }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    private func relayoutItems() {
        if vertical, columns == 1 {
            let buttonCount = entries.filter { !$0.isDivider }.count
            let dividerCount = entries.filter { $0.isDivider }.count
            let naturalButtons = entries.filter { !$0.isDivider }.reduce(CGFloat(0)) { $0 + $1.length }
            let targetScale: CGFloat = 1.0
            let edgePad: CGFloat = 4
            let baseGap: CGFloat = 2
            let baseDividerStep: CGFloat = 9
            let naturalOverhead = edgePad * 2 + CGFloat(max(0, buttonCount - 1)) * baseGap + CGFloat(dividerCount) * baseDividerStep
            let naturalHeight = naturalOverhead + naturalButtons * targetScale

            let compactGap: CGFloat = 1
            let compactDividerStep: CGFloat = 6
            let compactOverhead = edgePad * 2 + CGFloat(max(0, buttonCount - 1)) * compactGap + CGFloat(dividerCount) * compactDividerStep

            let useCompact = fittedMaxHeight.map { $0 < naturalHeight } ?? false
            let gap = useCompact ? compactGap : baseGap
            let dividerStep = useCompact ? compactDividerStep : baseDividerStep
            let overhead = useCompact ? compactOverhead : naturalOverhead

            let scale: CGFloat
            if let maxH = fittedMaxHeight, maxH < naturalHeight, buttonCount > 0 {
                let availableButtons = max(CGFloat(buttonCount) * 18, maxH - overhead)
                scale = min(targetScale, availableButtons / max(1, naturalButtons))
            } else {
                scale = targetScale
            }

            let buttonSize = max(18, (28 * scale + 0.001).rounded(.down))
            let stripW = buttonSize + edgePad * 2
            var y = edgePad
            for (index, entry) in entries.enumerated() {
                if entry.isDivider {
                    let prevHasGap = index > 0 && !entries[index - 1].isDivider
                    let dividerY = y + (dividerStep - (prevHasGap ? gap : 0) - 1) / 2
                    entry.view.frame = CGRect(x: edgePad + 5, y: dividerY, width: stripW - (edgePad + 5) * 2, height: 1)
                    y += dividerStep
                } else {
                    let h = max(18, (entry.length * scale + 0.001).rounded(.down))
                    let w = stripW - edgePad * 2
                    entry.view.frame = CGRect(x: edgePad, y: y, width: w, height: h)
                    y += h + gap
                }
            }
            let totalH = y - (entries.last?.isDivider == false ? gap : 0) + edgePad
            setFrameSize(CGSize(width: stripW, height: totalH))
            glass.cornerRadius = min(18, stripW / 2)
            glass.frame = bounds
            selectionHost.frame = bounds
            if let selectedButton {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                let radius = min(selectedButton.frame.width, selectedButton.frame.height) / 2
                selectionLayer.cornerRadius = radius
                selectionLayer.frame = selectedButton.frame
                selectionSheen.cornerRadius = radius
                selectionSheen.frame = selectionLayer.bounds
                CATransaction.commit()
            }
            return
        }

        offset = 4
        gridColumn = 0
        for (index, entry) in entries.enumerated() {
            if entry.isDivider {
                if vertical && columns > 1 && gridColumn > 0 {
                    gridColumn = 0
                    offset += 30
                }
                if vertical {
                    let stripW = CGFloat(columns) * 30 + 6
                    entry.view.frame = .init(x: 9, y: offset + 2, width: stripW - 18, height: 1)
                    offset += 7
                } else {
                    let prevHasGap = index > 0 && !entries[index - 1].isDivider
                    let dividerX = offset + (9 - (prevHasGap ? 2 : 0) - 1) / 2
                    entry.view.frame = .init(x: dividerX, y: 9, width: 1, height: 18)
                    offset += 9
                }
            } else if vertical && columns > 1 {
                let x = 4 + CGFloat(gridColumn) * 30
                entry.view.frame = .init(x: x, y: offset, width: 28, height: entry.length)
                gridColumn += 1
                if gridColumn >= columns {
                    gridColumn = 0
                    offset += entry.length + 2
                }
            } else {
                entry.view.frame = vertical ? .init(x: 4, y: offset, width: 28, height: entry.length)
                    : .init(x: offset, y: 4, width: entry.length, height: 28)
                offset += entry.length + 2
            }
        }
        updateSize()
    }

    private func updateSize() {
        let size: CGSize
        if vertical {
            let trailingRow: CGFloat = (columns > 1 && gridColumn > 0) ? 30 : 0
            size = CGSize(width: CGFloat(columns) * 30 + 6, height: offset + trailingRow + 3)
        } else {
            let trailingPad: CGFloat = entries.last?.isDivider == false ? 2 : 4
            size = CGSize(width: offset + trailingPad, height: 36)
        }
        setFrameSize(size)
        glass.frame = bounds
        selectionHost.frame = bounds
    }

    func setRevealed(_ visible: Bool) {
        if !visible {
            if !isHidden { isHidden = true }
            return
        }
        let wasHidden = isHidden
        isHidden = false
        guard wasHidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window?.isVisible == true else {
            alphaValue = 1
            return
        }
        alphaValue = 0
        if let layer {
            let cx = bounds.midX, cy = bounds.midY
            var scaled = CATransform3DMakeTranslation(cx, cy, 0)
            scaled = CATransform3DScale(scaled, 0.94, 0.94, 1)
            scaled = CATransform3DTranslate(scaled, -cx, -cy, 0)
            let spring = CASpringAnimation(keyPath: "transform")
            spring.fromValue = NSValue(caTransform3D: scaled)
            spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            spring.damping = 16
            spring.stiffness = 340
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: "reveal")
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }
}
