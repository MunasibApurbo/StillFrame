import AppKit

final class PassThroughGlassContainer: NSGlassEffectContainerView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === self || hit === contentView { return nil }
        return hit
    }
}

final class FlippedHostView: NSView {
    override var isFlipped: Bool { true }
}

func isDarkAppearance(_ appearance: NSAppearance) -> Bool {
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
}

// Desktudio's adaptive plate, legend and light keycap surface.
enum StudioPalette {
    static let plate = NSColor(srgbRed: 207/255, green: 209/255, blue: 214/255, alpha: 1)
    static let darkPlate = NSColor(srgbRed: 18/255, green: 19/255, blue: 21/255, alpha: 1)
    static let ink = NSColor(srgbRed: 38/255, green: 39/255, blue: 43/255, alpha: 1)
    static let lightInk = NSColor(srgbRed: 232/255, green: 232/255, blue: 235/255, alpha: 1)
    static let surface = NSColor(srgbRed: 252/255, green: 252/255, blue: 253/255, alpha: 1)
}

func adaptiveGlassTint(for appearance: NSAppearance) -> NSColor? {
    nil
}

func brandSolidSurface(for appearance: NSAppearance) -> NSColor {
    isDarkAppearance(appearance)
        ? NSColor(srgbRed: 32/255, green: 39/255, blue: 30/255, alpha: 1)
        : NSColor(srgbRed: 242/255, green: 244/255, blue: 234/255, alpha: 1)
}

func brandSolidInk(for appearance: NSAppearance, alpha: CGFloat = 1.0) -> NSColor {
    (isDarkAppearance(appearance)
        ? NSColor(srgbRed: 239/255, green: 242/255, blue: 230/255, alpha: 1)
        : NSColor(srgbRed: 31/255, green: 48/255, blue: 28/255, alpha: 1)).withAlphaComponent(alpha)
}

func brandSolidSelected(for appearance: NSAppearance, prominent: Bool = false) -> NSColor {
    if isDarkAppearance(appearance) {
        return prominent
            ? NSColor(srgbRed: 70/255, green: 95/255, blue: 62/255, alpha: 1)
            : NSColor(srgbRed: 57/255, green: 77/255, blue: 51/255, alpha: 1)
    }
    return prominent
        ? NSColor(srgbRed: 215/255, green: 223/255, blue: 140/255, alpha: 1)
        : NSColor(srgbRed: 226/255, green: 232/255, blue: 168/255, alpha: 1)
}

func brandSolidAccent(for appearance: NSAppearance, alpha: CGFloat = 1.0) -> NSColor {
    (isDarkAppearance(appearance) ? StillFrameLogo.citron : StillFrameLogo.olive).withAlphaComponent(alpha)
}

func brandSolidOnAccent(for appearance: NSAppearance) -> NSColor {
    isDarkAppearance(appearance) ? StillFrameLogo.olive : StillFrameLogo.citron
}

@MainActor func makeAdaptiveOverlaySurface(
    frame: CGRect,
    cornerRadius: CGFloat,
    interactive: Bool = false,
    for appearance: NSAppearance,
    content: NSView
) -> NSView {
    if GlassPreference.usesSolidSurface {
        let host = NSView(frame: frame)
        host.wantsLayer = true
        host.layer?.cornerRadius = cornerRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        let fill = brandSolidSurface(for: appearance)
        let stroke = brandSolidAccent(for: appearance, alpha: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.45 : 0.14)
        appearance.performAsCurrentDrawingAppearance {
            host.layer?.backgroundColor = fill.cgColor
            host.layer?.borderWidth = 0.8
            host.layer?.borderColor = stroke.cgColor
        }
        content.frame = host.bounds
        content.autoresizingMask = [.width, .height]
        host.addSubview(content)
        return host
    }
    let glass = NSGlassEffectView(frame: frame)
    glass.cornerRadius = cornerRadius
    if interactive, #available(macOS 27.0, *) { glass.effectIsInteractive = true }
    configureGlassEffectView(glass, for: appearance)
    content.frame = glass.bounds
    content.autoresizingMask = [.width, .height]
    glass.contentView = content
    return glass
}

@MainActor func configureGlassEffectView(_ glass: NSGlassEffectView, for appearance: NSAppearance) {
    glass.wantsLayer = true
    if GlassPreference.usesSolidSurface {
        glass.style = .regular
        glass.tintColor = nil
        let fill = brandSolidSurface(for: appearance)
        appearance.performAsCurrentDrawingAppearance {
            glass.layer?.backgroundColor = fill.cgColor
        }
        glass.alphaValue = 1
    } else {
        // Pure native macOS Liquid Glass — zero tint override so System Settings › Appearance › Liquid Glass controls it directly.
        glass.style = .regular
        glass.tintColor = nil
        glass.layer?.backgroundColor = nil
    }
}

@MainActor func applyConfiguredAppearance(to window: NSWindow?, preference: AppearancePreference? = nil) {
    let pref = preference ?? AppearancePreference.current
    NSApp.appearance = pref.nsAppearance
    window?.appearance = pref.nsAppearance
}

func adaptiveForeground(for appearance: NSAppearance, alpha: CGFloat = 1.0) -> NSColor {
    if GlassPreference.usesSolidSurface {
        return brandSolidInk(for: appearance, alpha: alpha)
    }
    return isDarkAppearance(appearance)
        ? StudioPalette.lightInk.withAlphaComponent(alpha)
        : StudioPalette.ink.withAlphaComponent(alpha)
}

func adaptiveHoverFill(for appearance: NSAppearance) -> NSColor {
    if GlassPreference.usesSolidSurface {
        return brandSolidAccent(for: appearance, alpha: isDarkAppearance(appearance) ? 0.14 : 0.11)
    }
    return isDarkAppearance(appearance)
        ? NSColor.white.withAlphaComponent(0.15)
        : NSColor.black.withAlphaComponent(0.08)
}

func animateLayerTransform(_ targetLayer: CALayer?, to end: CATransform3D, visible: Bool, key: String = "hoverScale") {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
          visible,
          let targetLayer else {
        targetLayer?.transform = end
        return
    }
    let current = targetLayer.presentation()?.transform ?? targetLayer.transform
    let spring = CASpringAnimation(keyPath: "transform")
    spring.fromValue = NSValue(caTransform3D: current)
    spring.toValue = NSValue(caTransform3D: end)
    spring.damping = 24
    spring.stiffness = 560
    spring.duration = spring.settlingDuration
    targetLayer.transform = end
    targetLayer.add(spring, forKey: key)
}

func makeLayerTransform(
    in rect: CGRect,
    scaleX: CGFloat,
    scaleY: CGFloat,
    rotationDegrees: Double = 0,
    offset: CGSize = .zero,
    isFlipped: Bool = false
) -> CATransform3D {
    let rad = CGFloat(rotationDegrees * .pi / 180) * (isFlipped ? 1 : -1)
    let dy = isFlipped ? offset.height : -offset.height
    if scaleX == 1, scaleY == 1, rad == 0, offset.width == 0, dy == 0 {
        return CATransform3DIdentity
    }
    var t = CATransform3DMakeTranslation(rect.midX + offset.width, rect.midY + dy, 0)
    if rad != 0 { t = CATransform3DRotate(t, rad, 0, 0, 1) }
    if scaleX != 1 || scaleY != 1 { t = CATransform3DScale(t, scaleX, scaleY, 1) }
    return CATransform3DTranslate(t, -rect.midX, -rect.midY, 0)
}
