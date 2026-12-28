import AppKit

private extension SymbolMotion {
    var hoverScale: CGSize {
        switch self {
        case .compressInward: return CGSize(width: 0.91, height: 0.91)
        case .quarterTurn, .flipHalf: return CGSize(width: 1.06, height: 1.06)
        case .splitVertical: return CGSize(width: 0.98, height: 1.07)
        case .splitHorizontal: return CGSize(width: 1.07, height: 0.98)
        default: return CGSize(width: 1.05, height: 1.05)
        }
    }

    var hoverRotationDegrees: Double {
        switch self {
        case .quarterTurn: return 90
        case .flipHalf: return 180
        default: return 0
        }
    }
}

final class ToolButton: NSButton {
    private let invoke: () -> Void
    private let symbolName: String
    private var tracking: NSTrackingArea?
    private var hover = false
    private let iconView = NSImageView()
    private let sheenLayer = CAGradientLayer()
    private let hasTextLabel: Bool
    private var lastBackground: NSColor?
    private var lastTint: NSColor?
    private var lastBorder: NSColor?
    private var lastIsDark: Bool?
    var usesExternalSelectionPill = false { didSet { if oldValue != usesExternalSelectionPill { refresh() } } }
    var active = false {
        didSet {
            if oldValue != active {
                if active && !hasTextLabel && customTint == nil && window?.isVisible == true {
                    SymbolMotion.triggerAction(symbol: symbolName, on: iconView)
                }
                refresh()
            }
        }
    }
    var accent = false { didSet { if oldValue != accent { refresh(force: true) } } }
    var customTint: NSColor? { didSet { if oldValue != customTint { refresh(force: true) } } }
    var onSecondaryClick: (() -> Void)?

    init(_ name: String, symbol: String, label: String = "", action: @escaping () -> Void) {
        invoke = action
        symbolName = symbol
        hasTextLabel = !label.isEmpty
        super.init(frame: .zero)
        let symbolImage = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium, scale: .medium))
        title = label
        if hasTextLabel {
            image = symbolImage
            imagePosition = .imageLeading
            imageHugsTitle = true
        } else {
            image = nil
            iconView.image = symbolImage
            iconView.imageScaling = .scaleNone
            iconView.wantsLayer = true
            addSubview(iconView)
        }
        font = .systemFont(ofSize: 12, weight: .semibold)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        setButtonType(.momentaryChange)
        target = self
        self.action = #selector(pressed)
        toolTip = name
        setAccessibilityLabel(name)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        sheenLayer.startPoint = CGPoint(x: 0.5, y: 0)
        sheenLayer.endPoint = CGPoint(x: 0.5, y: 1)
        sheenLayer.isHidden = true
        layer?.addSublayer(sheenLayer)
        refresh(force: true)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func syncSystemAppearance() { refresh(force: true) }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refresh(force: true)
    }

    private static func accentColors(for appearance: NSAppearance) -> (fill: NSColor, foreground: NSColor, border: NSColor) {
        if GlassPreference.usesSolidSurface {
            return (
                brandSolidAccent(for: appearance),
                brandSolidOnAccent(for: appearance),
                brandSolidAccent(for: appearance, alpha: 0.40)
            )
        }
        var fill = NSColor.controlAccentColor
        var foreground = NSColor.white
        var border = NSColor.white.withAlphaComponent(0.24)
        appearance.performAsCurrentDrawingAppearance {
            let accentSRGB = NSColor.controlAccentColor.usingColorSpace(.sRGB)
            let isDark = isDarkAppearance(appearance)
            if let srgb = accentSRGB, srgb.saturationComponent < 0.12 {
                // On Graphite macOS, use luminous frosted porcelain in Dark Mode and crisp obsidian glass in Light Mode.
                if isDark {
                    fill = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.92)
                    foreground = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
                    border = NSColor.white.withAlphaComponent(0.55)
                } else {
                    fill = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 0.88)
                    foreground = .white
                    border = NSColor.white.withAlphaComponent(0.14)
                }
            } else if let srgb = accentSRGB {
                let lum = 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
                fill = (NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.controlAccentColor)
                    .withAlphaComponent(isDark ? 0.86 : 0.92)
                foreground = lum > 0.62 ? NSColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 1) : .white
                border = NSColor.white.withAlphaComponent(isDark ? 0.24 : 0.30)
            }
        }
        return (fill, foreground, border)
    }

    static func selectionColors(for appearance: NSAppearance) -> (fill: NSColor, foreground: NSColor, border: NSColor, shadowOpacity: Float) {
        if GlassPreference.usesSolidSurface {
            let isDark = isDarkAppearance(appearance)
            return (
                brandSolidSelected(for: appearance),
                brandSolidInk(for: appearance),
                brandSolidAccent(for: appearance, alpha: isDark ? 0.34 : 0.24),
                isDark ? 0.16 : 0.08
            )
        }
        var fill = NSColor.white.withAlphaComponent(0.84)
        var foreground = adaptiveForeground(for: appearance)
        var border = NSColor.white.withAlphaComponent(0.92)
        var shadowOpacity: Float = 0.12
        appearance.performAsCurrentDrawingAppearance {
            let accentSRGB = NSColor.controlAccentColor.usingColorSpace(.sRGB)
            let isDark = isDarkAppearance(appearance)
            // Mirror Desktudio's luminous white base + subtle accent wash so selection stays crisp even under Graphite.
            if let srgb = accentSRGB, srgb.saturationComponent < 0.12 {
                if isDark {
                    fill = NSColor.white.withAlphaComponent(0.24)
                    foreground = .white
                    border = NSColor.white.withAlphaComponent(0.46)
                    shadowOpacity = 0.24
                } else {
                    fill = NSColor.white.withAlphaComponent(0.88)
                    foreground = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
                    border = NSColor.white.withAlphaComponent(0.94)
                    shadowOpacity = 0.12
                }
            } else if let srgb = accentSRGB {
                let base = isDark ? NSColor.white.withAlphaComponent(0.22) : NSColor.white.withAlphaComponent(0.84)
                let wash = srgb.withAlphaComponent(isDark ? 0.28 : 0.16)
                fill = base.blended(withFraction: isDark ? 0.48 : 0.24, of: wash) ?? wash
                foreground = isDark ? .white : NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
                border = isDark ? srgb.withAlphaComponent(0.52) : srgb.withAlphaComponent(0.48)
                shadowOpacity = isDark ? 0.24 : 0.12
            }
        }
        return (fill, foreground, border, shadowOpacity)
    }

    private static func swatchImage(for color: NSColor, isDark: Bool) -> NSImage {
        let size = CGSize(width: 16, height: 16)
        let img = NSImage(size: size, flipped: false) { rect in
            let dotRect = rect.insetBy(dx: 1.5, dy: 1.5)
            let path = NSBezierPath(ovalIn: dotRect)
            color.setFill()
            path.fill()
            let outerRim = isDark ? NSColor.white.withAlphaComponent(0.36) : NSColor.black.withAlphaComponent(0.24)
            outerRim.setStroke()
            path.lineWidth = 1.0
            path.stroke()
            return true
        }
        img.isTemplate = false
        return img
    }

    override func layout() {
        super.layout()
        let radius = min(bounds.width, bounds.height) / 2
        layer?.cornerRadius = radius
        sheenLayer.frame = bounds
        sheenLayer.cornerRadius = radius
        if !hasTextLabel {
            iconView.frame = bounds
        }
    }

    private func refresh(force: Bool = false) {
        let isDark = isDarkAppearance(effectiveAppearance)
        let appearanceChanged = lastIsDark != isDark
        lastIsDark = isDark

        var background: NSColor = .clear
        var borderColor: NSColor?
        var tint: NSColor = .labelColor
        var showSheen = false
        var shadowOpacity: Float = 0

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let palette = Self.accentColors(for: effectiveAppearance)
            let selection = Self.selectionColors(for: effectiveAppearance)
            if accent {
                let base = palette.fill
                if hover && isEnabled {
                    background = base.blended(withFraction: isDark ? 0.10 : 0.14, of: isDark ? .black : .white) ?? base
                } else {
                    background = base
                }
                borderColor = palette.border
                showSheen = true
                shadowOpacity = isDark ? 0.22 : 0.14
            } else if active && !usesExternalSelectionPill {
                background = selection.fill
                borderColor = selection.border
                showSheen = true
                shadowOpacity = selection.shadowOpacity
            } else if hover && isEnabled && !(active && usesExternalSelectionPill) {
                background = adaptiveHoverFill(for: effectiveAppearance)
            } else {
                background = .clear
            }

            if let customTint {
                tint = customTint.usingColorSpace(.sRGB) ?? customTint
            } else if accent {
                tint = palette.foreground
            } else if active {
                tint = selection.foreground
            } else {
                tint = adaptiveForeground(for: effectiveAppearance, alpha: isDark ? 0.90 : 0.88)
            }
        }

        layer?.borderWidth = borderColor != nil ? 0.75 : 0
        if force || appearanceChanged || lastBorder != borderColor {
            lastBorder = borderColor
            layer?.borderColor = borderColor?.cgColor
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheenLayer.isHidden = !showSheen
        if showSheen {
            sheenLayer.colors = [
                NSColor.white.withAlphaComponent(isDark ? 0.18 : 0.34).cgColor,
                NSColor.white.withAlphaComponent(0.0).cgColor
            ]
        }
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = shadowOpacity
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        CATransaction.commit()

        if force || appearanceChanged || lastBackground != background {
            lastBackground = background
            if !force && !appearanceChanged,
               !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
               window?.isVisible == true {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.14)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                layer?.backgroundColor = background.cgColor
                CATransaction.commit()
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.backgroundColor = background.cgColor
                CATransaction.commit()
            }
        }

        if force || appearanceChanged || lastTint != tint {
            lastTint = tint
            contentTintColor = tint
            if !hasTextLabel {
                if let customTint {
                    iconView.image = Self.swatchImage(for: customTint, isDark: isDark)
                    iconView.contentTintColor = nil
                } else {
                    iconView.contentTintColor = tint
                }
            } else {
                attributedTitle = NSAttributedString(string: title, attributes: [
                    .foregroundColor: tint,
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold)
                ])
            }
            needsDisplay = true
        }
    }

    private func semanticTransform(hovering: Bool, in rect: CGRect, isFlipped: Bool, extraScale: CGFloat = 1) -> CATransform3D {
        if hasTextLabel {
            let s = (hovering ? 1.02 : 1.0) * extraScale
            return makeLayerTransform(in: rect, scaleX: s, scaleY: s, isFlipped: isFlipped)
        }
        let motion = SymbolMotion.classify(symbolName)
        let sx = (hovering ? motion.hoverScale.width : 1.0) * extraScale
        let sy = (hovering ? motion.hoverScale.height : 1.0) * extraScale
        return makeLayerTransform(
            in: rect,
            scaleX: sx,
            scaleY: sy,
            rotationDegrees: hovering ? motion.hoverRotationDegrees : 0,
            isFlipped: isFlipped
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        hover = true
        refresh()
        NSCursor.arrow.set()
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        refresh()
    }

    private func clearHoverState() {
        hover = false
        if #available(macOS 14.0, *) {
            iconView.removeAllSymbolEffects()
        }
        iconView.layer?.removeAllAnimations()
        iconView.layer?.transform = CATransform3DIdentity
        refresh(force: true)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if event.modifierFlags.contains(.control), let onSecondaryClick {
            clearHoverState()
            onSecondaryClick()
            return
        }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if let onSecondaryClick {
            clearHoverState()
            onSecondaryClick()
            return
        }
        super.rightMouseDown(with: event)
    }

    @objc private func pressed() {
        guard isEnabled else { return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window?.isVisible == true {
            if !hasTextLabel && customTint == nil {
                SymbolMotion.triggerAction(symbol: symbolName, on: iconView)
            }
            let targetView: NSView = hasTextLabel ? self : iconView
            if let targetLayer = targetView.layer {
                let start = semanticTransform(hovering: false, in: targetView.bounds, isFlipped: targetView.isFlipped, extraScale: 0.86)
                let end = CATransform3DIdentity
                let spring = CASpringAnimation(keyPath: "transform")
                spring.fromValue = NSValue(caTransform3D: start)
                spring.toValue = NSValue(caTransform3D: end)
                spring.damping = 22
                spring.stiffness = 560
                spring.duration = spring.settlingDuration
                targetLayer.transform = end
                targetLayer.add(spring, forKey: "tapPop")
            }
        }
        invoke()
    }
}

final class DragGripButton: NSButton, NSDraggingSource {
    private let symbolName: String
    private let imageProvider: () -> URL?
    private let previewProvider: (() -> NSImage?)?
    private let iconView = NSImageView()
    private var tracking: NSTrackingArea?
    private var dragStartPoint: NSPoint?
    private var hover = false

    init(_ name: String, symbol: String, previewProvider: (() -> NSImage?)? = nil, imageProvider: @escaping () -> URL?) {
        self.symbolName = symbol
        self.imageProvider = imageProvider
        self.previewProvider = previewProvider
        super.init(frame: .zero)
        title = ""
        image = nil
        imagePosition = .imageOnly
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium, scale: .medium))
        iconView.imageScaling = .scaleNone
        iconView.wantsLayer = true
        addSubview(iconView)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        toolTip = name
        setAccessibilityLabel(name)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        syncSystemAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func syncSystemAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = isDarkAppearance(effectiveAppearance)
            iconView.contentTintColor = adaptiveForeground(for: effectiveAppearance, alpha: isDark ? 0.90 : 0.88)
            layer?.backgroundColor = hover ? adaptiveHoverFill(for: effectiveAppearance).cgColor : NSColor.clear.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncSystemAppearance()
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        iconView.frame = bounds
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        syncSystemAppearance()
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        syncSystemAppearance()
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        dragStartPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartPoint = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStartPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 3,
              let fileURL = imageProvider() else { return }
        dragStartPoint = nil
        hover = false
        syncSystemAppearance()
        SymbolMotion.triggerAction(symbol: symbolName, on: iconView)
        let draggingItem = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        let preview = previewProvider?() ?? NSImage(contentsOf: fileURL) ?? NSImage(size: NSSize(width: 48, height: 36))
        draggingItem.setDraggingFrame(NSRect(x: 0, y: 0, width: 56, height: 42), contents: preview)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : [.copy, .generic]
    }
}
