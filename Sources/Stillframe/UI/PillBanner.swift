import AppKit

final class GlassPillBanner: NSView {
    private let glass = NSGlassEffectView()
    private let host = FlippedHostView()
    private let label = NSTextField(labelWithString: "")
    private var currentText = ""
    private var currentMaxWidth: CGFloat = 0
    private var lastExplicitColor: NSColor?
    private var lastIsDark: Bool?
    nonisolated(unsafe) private var glassObserver: NSObjectProtocol?
    var text: String { currentText }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        glass.style = .regular
        glass.autoresizingMask = [.width, .height]
        host.wantsLayer = true
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        host.autoresizingMask = [.width, .height]
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        label.drawsBackground = false
        label.isBezeled = false
        label.isEditable = false
        label.isSelectable = false
        host.addSubview(label)
        glass.contentView = host
        addSubview(glass)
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

    override func layout() {
        super.layout()
        let r = bounds.height / 2
        glass.frame = bounds
        glass.cornerRadius = r
        host.frame = bounds
        host.layer?.cornerRadius = r
        layer?.cornerRadius = r
        layoutLabel()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncSystemColors()
    }

    private func syncSystemColors() {
        let isDark = isDarkAppearance(effectiveAppearance)
        let isSolid = GlassPreference.usesSolidSurface
        lastIsDark = isDark
        effectiveAppearance.performAsCurrentDrawingAppearance {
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
                }
                host.frame = bounds
                host.layer?.backgroundColor = fill.cgColor
                wantsLayer = true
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
            label.textColor = adaptiveForeground(for: effectiveAppearance, alpha: 0.94)
        }
    }

    private func layoutLabel() {
        let horizontalInset: CGFloat = 10
        let availableWidth = max(0, bounds.width - horizontalInset * 2)
        let fitting = label.sizeThatFits(NSSize(width: availableWidth, height: .greatestFiniteMagnitude))
        let textHeight = min(bounds.height, ceil(fitting.height))
        let y = ((bounds.height - textHeight) / 2).rounded()
        label.frame = CGRect(x: horizontalInset, y: y, width: availableWidth, height: textHeight)
    }

    func update(text: String, font: NSFont, color: NSColor? = nil, maxWidth: CGFloat = 460) {
        let isDark = isDarkAppearance(effectiveAppearance)
        if text == currentText,
           label.font == font,
           lastExplicitColor == color,
           currentMaxWidth == maxWidth,
           lastIsDark == isDark {
            return
        }
        lastIsDark = isDark
        lastExplicitColor = color
        currentText = text
        currentMaxWidth = maxWidth
        let resolvedColor: NSColor
        if let color {
            var resolved = color
            effectiveAppearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB) ?? color
            }
            resolvedColor = resolved
        } else {
            resolvedColor = adaptiveForeground(for: effectiveAppearance, alpha: 0.94)
        }
        label.stringValue = text
        label.font = font
        label.textColor = resolvedColor
        configureGlassEffectView(glass, for: effectiveAppearance)
        let fitting = label.sizeThatFits(NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        let width = min(maxWidth, ceil(fitting.width) + 20)
        let height = max(24, ceil(fitting.height) + 8)
        setFrameSize(CGSize(width: width, height: height))
        glass.frame = bounds
        glass.cornerRadius = height / 2
        host.frame = glass.bounds
        layoutLabel()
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
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }
}

final class SizeMenuSliderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    private let slider = NSSlider()
    private let valueFormatter: (CGFloat) -> String
    private let onChange: (CGFloat) -> Void

    override var isFlipped: Bool { true }

    init(
        title: String,
        value: CGFloat,
        range: ClosedRange<CGFloat>,
        valueFormatter: @escaping (CGFloat) -> String,
        onChange: @escaping (CGFloat) -> Void
    ) {
        self.valueFormatter = valueFormatter
        self.onChange = onChange
        super.init(frame: CGRect(x: 0, y: 0, width: 216, height: 50))

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.frame = CGRect(x: 16, y: 6, width: 108, height: 16)
        addSubview(titleLabel)

        valueLabel.stringValue = valueFormatter(value)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        valueLabel.textColor = .labelColor
        valueLabel.alignment = .right
        valueLabel.frame = CGRect(x: 124, y: 6, width: 76, height: 16)
        addSubview(valueLabel)

        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        slider.doubleValue = Double(value)
        slider.controlSize = .small
        slider.isContinuous = true
        slider.setAccessibilityLabel(title)
        slider.target = self
        slider.action = #selector(sliderChanged)
        slider.frame = CGRect(x: 14, y: 24, width: 188, height: 20)
        addSubview(slider)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func sliderChanged() {
        let snapped = CGFloat(slider.doubleValue.rounded())
        if slider.doubleValue != Double(snapped) {
            slider.doubleValue = Double(snapped)
        }
        valueLabel.stringValue = valueFormatter(snapped)
        onChange(snapped)
    }
}
