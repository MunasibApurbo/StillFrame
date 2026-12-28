import AppKit
import SwiftUI

extension Color {
    static let brandTile = Color(nsColor: NSColor(name: nil) { appearance in
        isDarkAppearance(appearance) ? StillFrameLogo.olive : StillFrameLogo.citron
    })
    static let brandGlyph = Color(nsColor: NSColor(name: nil) { appearance in
        isDarkAppearance(appearance) ? StillFrameLogo.citron : StillFrameLogo.olive
    })
}

struct BrandMark: View {
    private static let mask = StillFrameLogo.image(side: 96, mask: true)
    var size: CGFloat = 18
    @State private var hovered = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Color.brandTile)
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(Color.primary.opacity(hovered ? 0.30 : 0.16), lineWidth: 0.75)
            Image(decorative: Self.mask, scale: 1)
                .renderingMode(.template)
                .resizable()
                .foregroundStyle(Color.brandGlyph)
        }
        .frame(width: size * 1.35, height: size * 1.35)
        .onHover { entering in
            hovered = entering
        }
    }
}

struct SpringCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14, extraBounce: 0), value: configuration.isPressed)
    }
}

@MainActor enum GlassPalette {
    private static let darkAppearance = NSAppearance(named: .darkAqua)
    private static let lightAppearance = NSAppearance(named: .aqua)
    private static var graphiteCache: [ColorScheme: Bool] = [:]
    private static let colorsObserver: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: NSColor.systemColorsDidChangeNotification,
        object: nil,
        queue: .main
    ) { _ in
        MainActor.assumeIsolated { graphiteCache.removeAll() }
    }

    static func isGraphite(for colorScheme: ColorScheme) -> Bool {
        _ = colorsObserver
        if let cached = graphiteCache[colorScheme] { return cached }
        let appearance = colorScheme == .dark ? darkAppearance : lightAppearance
        var result = false
        appearance?.performAsCurrentDrawingAppearance {
            if let srgb = NSColor.controlAccentColor.usingColorSpace(.sRGB) {
                result = srgb.saturationComponent < 0.12
            }
        }
        graphiteCache[colorScheme] = result
        return result
    }

    static func selectionGlass(for colorScheme: ColorScheme) -> Glass {
        if isGraphite(for: colorScheme) {
            return .regular.tint(Color.white.opacity(colorScheme == .dark ? 0.22 : 0.86)).interactive()
        }
        return .regular.tint(Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.18)).interactive()
    }

    static func selectionRim(for colorScheme: ColorScheme) -> Color {
        if isGraphite(for: colorScheme) {
            return colorScheme == .dark ? Color.white.opacity(0.32) : Color.white.opacity(0.95)
        }
        return colorScheme == .dark ? Color.white.opacity(0.28) : Color.accentColor.opacity(0.45)
    }

    static func selectionShadow(for colorScheme: ColorScheme) -> Color {
        Color.black.opacity(colorScheme == .dark ? 0.24 : 0.12)
    }

    static func cardRim(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
    }

    static func cardShadow(for colorScheme: ColorScheme) -> Color {
        Color.black.opacity(colorScheme == .dark ? 0.18 : 0.08)
    }

    static func rowHoverFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }
}

private struct AdaptiveLiquidGlassCard: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.insideGlassPanel) private var insidePanel

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if insidePanel {
            content.nestedSurface(shape, role: .card)
        } else {
            content
                .environment(\.insideGlassPanel, true)
                .clipShape(shape)
                .glassSurface(shape, interactive: false, elevation: .medium)
        }
    }
}

extension View {
    /// Renders a floating glass panel outside a panel, or a flat label-tinted card inside one
    /// so glass is never stacked on glass.
    func liquidGlassCard(cornerRadius: CGFloat = Corner.panel, colorScheme: ColorScheme) -> some View {
        modifier(AdaptiveLiquidGlassCard(cornerRadius: cornerRadius))
    }
}

private struct ActivePillAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Desktudio-style single sliding selection pill segmented control.
/// Automatically draws as a floating glass pill when outside a panel, or a recessed track inside one.
struct GlassPillSegment<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var symbol: ((Option) -> String)? = nil
    var spacing: CGFloat = 2
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 6
    var fontSize: CGFloat = 11.5
    var expandWidth: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.insideGlassPanel) private var insidePanel

    var body: some View {
        let track = HStack(spacing: spacing) {
            ForEach(options) { option in
                PillSegmentButton(
                    title: title(option),
                    symbol: symbol?(option),
                    isSelected: selection == option,
                    horizontalPadding: horizontalPadding,
                    verticalPadding: verticalPadding,
                    fontSize: fontSize,
                    expandWidth: expandWidth
                ) {
                    guard selection != option else { return }
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
                    if reduceMotion {
                        selection = option
                    } else {
                        withAnimation(Motion.select) {
                            selection = option
                        }
                    }
                }
                .anchorPreference(key: ActivePillAnchorKey.self, value: .bounds) { anchor in
                    selection == option ? anchor : nil
                }
            }
        }
        .frame(maxWidth: expandWidth ? .infinity : nil)
        .backgroundPreferenceValue(ActivePillAnchorKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    let rect = proxy[anchor]
                    GlassSelectionIndicator(shape: Capsule())
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .animation(reduceMotion ? nil : Motion.select, value: selection)
                }
            }
            .allowsHitTesting(false)
        }
        .environment(\.insideGlassPanel, true)
        .padding(3)

        if insidePanel {
            track
                .nestedSurface(Capsule(), role: .track)
        } else {
            track
                .glassSurface(elevation: .low)
                .environment(\.insideGlassPanel, false)
        }
    }
}

private struct PillSegmentButton: View {
    let title: String
    let symbol: String?
    let isSelected: Bool
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let fontSize: CGFloat
    let expandWidth: Bool
    let action: () -> Void

    @State private var hovered = false
    @State private var hoverTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            if !reduceMotion { hoverTick += 1 }
            action()
        } label: {
            HStack(spacing: 5) {
                if let symbol {
                    HoverSymbol(
                        systemName: symbol,
                        size: fontSize - 0.5,
                        weight: .semibold,
                        active: isSelected,
                        hoverTick: hoverTick
                    )
                }
                Text(title)
                    .font(.system(size: fontSize, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(isSelected || hovered ? Color.primary : GlassInk.secondary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: expandWidth ? .infinity : nil)
            .background {
                if hovered && !isSelected {
                    GlassHoverIndicator(shape: Capsule())
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .onHover { entering in
            hovered = entering
        }
    }
}

struct GroupedSection<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.studioHeading)
            VStack(spacing: 0) {
                Group(subviews: content) { subviews in
                    ForEach(subviews) { subview in
                        if subview.id != subviews.first?.id {
                            Divider().opacity(0.4)
                        }
                        subview
                    }
                }
            }
            if let footer {
                Text(footer)
                    .font(.studioDetail)
                    .foregroundStyle(GlassInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One row in a `GroupedSection`: label (and optional detail) on the left, value or control on the right.
struct GroupedRow<Trailing: View>: View {
    let label: String
    var symbol: String? = nil
    var detail: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .medium))
                    .imageScale(.medium)
                    .frame(width: 18, height: 18)
                    .foregroundStyle(GlassInk.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.studioBody)
                if let detail {
                    Text(detail)
                        .font(.studioMeta)
                        .foregroundStyle(GlassInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 6)
        .frame(minHeight: Hit.row)
    }
}

struct SettingSwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        GroupedRow(label: title) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(AccentSwitchStyle())
        }
    }
}

struct SettingsSegment<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    var fill = false

    var body: some View {
        GlassSegmented(selection: $selection, options: options.map { ($0, title($0)) }, size: .small, fill: fill)
    }
}

struct PillMenuButton<Value: Hashable & Identifiable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    var width: CGFloat = 152

    @State private var hovered = false
    @State private var hoverTick = 0
    @State private var anchorBox = MenuAnchorBox()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.insideGlassPanel) private var insidePanel

    private var entries: [GlassMenuEntry] {
        options.map { option in
            GlassMenuEntry(label(option), checked: option == selection) {
                selection = option
            }
        }
    }

    var body: some View {
        Button {
            if !reduceMotion { hoverTick += 1 }
            anchorBox.popUp(entries)
        } label: {
            HStack(spacing: 8) {
                Text(label(selection))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                HoverSymbol(
                    systemName: "chevron.up.chevron.down",
                    size: 9.5,
                    weight: .semibold,
                    hoverTick: hoverTick
                )
                .foregroundStyle(hovered ? Color.primary : GlassInk.secondary)
            }
            .padding(.horizontal, 12)
            .frame(width: width, height: Hit.compact)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .background(MenuAnchorRepresentable(box: anchorBox))
        .modifier(ControlSurfaceModifier(interactive: true, hovering: hovered, insidePanel: insidePanel))
        .fixedSize()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .onHover { entering in
            hovered = entering
        }
    }
}

private struct ControlSurfaceModifier: ViewModifier {
    let interactive: Bool
    let hovering: Bool
    let insidePanel: Bool

    func body(content: Content) -> some View {
        if insidePanel {
            content.nestedSurface(Capsule(), role: .control, hovering: hovering)
        } else {
            content.glassSurface(Capsule(), interactive: interactive, elevation: .low)
        }
    }
}

struct GlassCapsuleButton: View {
    let title: String
    var symbol: String? = nil
    var badge: String? = nil
    var tint: Color? = nil
    var foreground: Color = .primary
    var fontSize: CGFloat = 11.5
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 6
    var expandWidth: Bool = false
    var tintFillOpacity: Double = 0.16
    var tintBorderOpacity: Double = 0.36
    let action: () -> Void

    @State private var hovered = false
    @State private var hoverTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.insideGlassPanel) private var insidePanel
    @Environment(\.isEnabled) private var isEnabled

    private var isProminent: Bool { tint == .accentColor }
    private var isDestructive: Bool { tint != nil && tint != .accentColor && tintFillOpacity > 0.25 }

    private var effectiveForeground: Color {
        if isDestructive { return .red }
        return foreground
    }

    private var buttonLabel: some View {
        HStack(spacing: 5) {
            if let symbol {
                HoverSymbol(
                    systemName: symbol,
                    size: fontSize - 0.5,
                    weight: (isProminent || isDestructive) ? .semibold : .medium,
                    hoverTick: hoverTick
                )
            }
            Text(title)
                .font(.system(size: fontSize, weight: (isProminent || isDestructive) ? .semibold : .medium))
                .lineLimit(1)
            if let badge {
                Text(badge)
                    .font(.system(size: max(10, fontSize - 1), weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
            }
        }
        .foregroundStyle(effectiveForeground)
        .frame(maxWidth: expandWidth ? .infinity : nil)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .contentShape(Capsule())
    }

    var body: some View {
        Button {
            if !reduceMotion { hoverTick += 1 }
            action()
        } label: {
            if isProminent {
                buttonLabel
                    .glassSurface(Capsule(), interactive: isEnabled, elevation: insidePanel ? .none : .low, prominent: isEnabled)
            } else if isDestructive {
                buttonLabel
                    .background(Capsule().fill(Color.red.opacity(hovered ? 0.16 : 0.10)))
                    .overlay(Capsule().strokeBorder(Color.red.opacity(0.35), lineWidth: 0.8))
                    .clipShape(Capsule())
            } else if insidePanel {
                buttonLabel
                    .nestedSurface(Capsule(), role: .control, hovering: hovered)
            } else {
                buttonLabel
                    .glassSurface(Capsule(), interactive: isEnabled, elevation: .low)
            }
        }
        .buttonStyle(PressScaleButtonStyle())
        .opacity(isEnabled ? 1 : Dim.disabled)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .onHover { entering in
            hovered = entering
        }
    }
}

struct GlassCircleButton: View {
    let symbol: String
    var diameter: CGFloat = 24
    var iconSize: CGFloat = 10
    var weight: Font.Weight = .medium
    var foreground: Color = .primary
    let action: () -> Void

    @State private var hovered = false
    @State private var hoverTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.insideGlassPanel) private var insidePanel
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let content = HoverSymbol(
            systemName: symbol,
            size: iconSize,
            weight: weight,
            hoverTick: hoverTick
        )
        .foregroundStyle(hovered ? foreground : foreground.opacity(0.84))
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())

        Button {
            if !reduceMotion { hoverTick += 1 }
            action()
        } label: {
            if insidePanel {
                content.nestedSurface(Circle(), role: .control, hovering: hovered)
            } else {
                content.glassSurface(Circle(), interactive: isEnabled, elevation: .low)
            }
        }
        .buttonStyle(PressScaleButtonStyle())
        .opacity(isEnabled ? 1 : Dim.disabled)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .onHover { entering in
            hovered = entering
        }
    }
}

struct GlassTogglePill: View {
    let title: String
    let symbol: String
    @Binding var isOn: Bool
    var fontSize: CGFloat = 11.5
    var horizontalPadding: CGFloat = 11
    var verticalPadding: CGFloat = 6
    var expandWidth: Bool = false

    @State private var hovered = false
    @State private var hoverTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.insideGlassPanel) private var insidePanel

    var body: some View {
        let content = HStack(spacing: 5) {
            HoverSymbol(
                systemName: symbol,
                size: fontSize - 1,
                weight: .semibold,
                active: isOn,
                hoverTick: hoverTick
            )
            Text(title)
                .font(.system(size: fontSize, weight: isOn ? .semibold : .medium))
                .lineLimit(1)
        }
        .foregroundStyle(isOn || hovered ? Color.primary : GlassInk.secondary)
        .frame(maxWidth: expandWidth ? .infinity : nil)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .contentShape(Capsule())

        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
            if reduceMotion {
                isOn.toggle()
            } else {
                withAnimation(Motion.select) {
                    isOn.toggle()
                }
                hoverTick += 1
            }
        } label: {
            if isOn {
                content.glassSurface(Capsule(), interactive: true, elevation: insidePanel ? .none : .low, prominent: true)
            } else if insidePanel {
                content.nestedSurface(Capsule(), role: .control, hovering: hovered)
            } else {
                content.glassSurface(Capsule(), interactive: true, elevation: .low)
            }
        }
        .buttonStyle(PressScaleButtonStyle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .accessibilityValue(isOn ? "On" : "Off")
        .onHover { entering in
            hovered = entering
        }
    }
}
