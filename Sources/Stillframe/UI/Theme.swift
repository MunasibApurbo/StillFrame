import AppKit
@_exported import MunasibSuiteUI
import SwiftUI

// MARK: - Glass Environment & Nesting Guard

private struct InsideGlassPanelKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside floating glass panels, trays, and popovers so nested controls render clean
    /// translucent tints rather than stacking a second `.glassEffect` pass on top of glass.
    var insideGlassPanel: Bool {
        get { self[InsideGlassPanelKey.self] }
        set { self[InsideGlassPanelKey.self] = newValue }
    }
}

// MARK: - Still Frame GlassResolver Extensions

extension GlassResolver {
    /// Elevated luminous selection pill (or 100% opaque matte brand pill in Solid mode).
    func selectionTokens(prominent: Bool = false) -> (base: Color, accent: Color, border: LinearGradient, borderWidth: CGFloat, shadowOpacity: Double) {
        let bw: CGFloat = highContrast ? 1.25 : 0.8
        if isSolid {
            if isDark {
                let stroke = BrandSolid.citron.opacity(highContrast ? 0.72 : 0.34)
                return (
                    base: BrandSolid.selected(isDark: true, prominent: prominent),
                    accent: .clear,
                    border: LinearGradient(colors: [stroke, stroke], startPoint: .top, endPoint: .bottom),
                    borderWidth: bw,
                    shadowOpacity: 0.16
                )
            }
            let stroke = BrandSolid.olive.opacity(highContrast ? 0.55 : 0.24)
            return (
                base: BrandSolid.selected(isDark: false, prominent: prominent),
                accent: .clear,
                border: LinearGradient(colors: [stroke, stroke], startPoint: .top, endPoint: .bottom),
                borderWidth: bw,
                shadowOpacity: 0.08
            )
        }
        if isDark {
            let strokeTop = Color.white.opacity(highContrast ? 0.75 : 0.30)
            let strokeBottom = highContrast ? Color.accentColor.opacity(0.88) : Color.white.opacity(0.14)
            return (
                base: Color.white.opacity(0.20),
                accent: prominent ? Color.accentColor.opacity(0.28) : .clear,
                border: LinearGradient(colors: [strokeTop, strokeBottom], startPoint: .top, endPoint: .bottom),
                borderWidth: bw,
                shadowOpacity: 0.20
            )
        }
        let strokeTop = Color.white.opacity(0.92)
        let strokeBottom = highContrast ? Color.accentColor.opacity(0.88) : Color.black.opacity(0.08)
        return (
            base: Color.white.opacity(0.86),
            accent: prominent ? Color.accentColor.opacity(0.18) : .clear,
            border: LinearGradient(colors: [strokeTop, strokeBottom], startPoint: .top, endPoint: .bottom),
            borderWidth: bw,
            shadowOpacity: 0.10
        )
    }
}

struct GlassEnvironment: DynamicProperty {
    @AppStorage(GlassKeys.style) var preference: GlassPreference = .glass
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.colorSchemeContrast) var contrast

    var resolver: GlassResolver {
        GlassResolver(
            preference: preference,
            scheme: scheme,
            reduceTransparency: reduceTransparency,
            highContrast: contrast == .increased
        )
    }
}

// MARK: - Modifiers & Containers

enum GlassElevation {
    case none, low, medium, high

    var shadow: (opacity: Double, radius: CGFloat, y: CGFloat) {
        switch self {
        case .none: return (0, 0, 0)
        case .low: return (0.12, 6, 3)
        case .medium: return (0.18, 10, 5)
        case .high: return (0.24, 22, 11)
        }
    }
}

struct GlassContainer<Content: View>: View {
    var spacing: CGFloat = Space.s
    @ViewBuilder var content: Content

    var body: some View {
        GlassEffectContainer(spacing: spacing) {
            content
        }
    }
}

private struct SelectionFillLayers<S: InsettableShape>: View {
    let shape: S
    let tokens: (base: Color, accent: Color, border: LinearGradient, borderWidth: CGFloat, shadowOpacity: Double)

    var body: some View {
        ZStack {
            shape.fill(tokens.base)
            shape.fill(tokens.accent)
        }
        .overlay {
            shape.strokeBorder(tokens.border, lineWidth: tokens.borderWidth).allowsHitTesting(false)
        }
    }
}

private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let elevation: GlassElevation
    var prominent = false
    @Environment(\.insideGlassPanel) private var insidePanel
    private let env = GlassEnvironment()

    func body(content: Content) -> some View {
        let r = env.resolver
        let s = elevation.shadow
        Group {
            if r.isSolid {
                if prominent {
                    content
                        .background(GlassSelectionIndicator(shape: shape, prominent: true))
                } else {
                    content
                        .foregroundStyle(r.primaryInk)
                        .background(shape.fill(insidePanel ? r.fill(interactive ? .control : .card) : r.solidFill))
                        .overlay(shape.strokeBorder(insidePanel ? r.nestedStroke : r.solidStroke, lineWidth: r.rimWidth).allowsHitTesting(false))
                }
            } else if prominent {
                content
                    .glassEffect(
                        .regular.tint(Color.accentColor.opacity(r.isDark ? 0.42 : 0.26)).interactive(interactive),
                        in: shape
                    )
            } else {
                content
                    .glassEffect(.regular.interactive(interactive), in: shape)
            }
        }
        .shadow(color: .black.opacity(insidePanel || !r.isSolid ? 0 : s.opacity), radius: s.radius, y: s.y)
    }
}

private struct GlassSelectable<S: InsettableShape>: ViewModifier {
    let shape: S
    let selected: Bool
    let hovering: Bool

    func body(content: Content) -> some View {
        content.background {
            if selected {
                GlassSelectionIndicator(shape: shape)
            } else if hovering {
                GlassHoverIndicator(shape: shape)
            }
        }
    }
}

struct GlassHoverIndicator<S: InsettableShape>: View {
    let shape: S
    private let env = GlassEnvironment()

    var body: some View {
        shape.fill(env.resolver.fill(.control, hovering: true))
            .allowsHitTesting(false)
    }
}

struct GlassSelectionIndicator<S: InsettableShape>: View {
    let shape: S
    var prominent = false
    @Environment(\.insideGlassPanel) private var insidePanel
    private let env = GlassEnvironment()

    var body: some View {
        let r = env.resolver
        let t = r.selectionTokens(prominent: prominent)
        let fillView = SelectionFillLayers(shape: shape, tokens: t)
            .shadow(color: .black.opacity(t.shadowOpacity), radius: 3, y: 1.5)

        if r.isSolid {
            fillView.allowsHitTesting(false)
        } else {
            shape.fill(.clear)
                .glassEffect(.regular.interactive(), in: shape)
                .allowsHitTesting(false)
        }
    }
}

private struct NestedSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let role: NestedRole
    let hovering: Bool
    private let env = GlassEnvironment()

    func body(content: Content) -> some View {
        let r = env.resolver
        if r.isSolid {
            content
                .background(shape.fill(r.fill(role, hovering: hovering)).allowsHitTesting(false))
                .overlay(shape.strokeBorder(r.nestedStroke, lineWidth: r.rimWidth).allowsHitTesting(false))
        } else {
            let interactive = role == .control
            content
                .background {
                    if interactive && hovering {
                        shape.fill(Color.primary.opacity(r.isDark ? 0.08 : 0.05))
                            .allowsHitTesting(false)
                    }
                }
                .background(
                    Color.clear
                        .glassEffect(.regular.interactive(interactive), in: shape)
                        .allowsHitTesting(false)
                )
        }
    }
}

private struct Chip<S: InsettableShape>: ViewModifier {
    let shape: S
    let selected: Bool
    let hovering: Bool
    @Environment(\.isEnabled) private var isEnabled
    private let env = GlassEnvironment()

    func body(content: Content) -> some View {
        let r = env.resolver
        content
            .background {
                if selected {
                    GlassSelectionIndicator(shape: shape)
                } else if r.isSolid {
                    shape.fill(r.fill(.control, hovering: hovering && isEnabled))
                        .overlay(shape.strokeBorder(r.nestedStroke, lineWidth: r.rimWidth))
                        .allowsHitTesting(false)
                } else {
                    Color.clear
                        .background {
                            if hovering && isEnabled {
                                shape.fill(Color.primary.opacity(r.isDark ? 0.08 : 0.05))
                            }
                        }
                        .glassEffect(.regular.interactive(isEnabled), in: shape)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : Dim.disabled)
            .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

extension View {
    func selectionAnchor<ID: Hashable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        matchedGeometryEffect(id: id, in: namespace, isSource: true)
    }

    func slidingSelection<ID: Hashable>(_ selection: ID, in namespace: Namespace.ID) -> some View {
        background {
            GlassSelectionIndicator(shape: Capsule())
                .matchedGeometryEffect(id: selection, in: namespace, isSource: false)
                .allowsHitTesting(false)
        }
    }

    func glassSurface<S: InsettableShape>(
        _ shape: S,
        interactive: Bool = false,
        elevation: GlassElevation = .none,
        prominent: Bool = false
    ) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive, elevation: elevation, prominent: prominent))
    }

    func glassSurface(
        interactive: Bool = false,
        elevation: GlassElevation = .none,
        prominent: Bool = false
    ) -> some View {
        glassSurface(Capsule(), interactive: interactive, elevation: elevation, prominent: prominent)
    }

    /// Large floating panel: clipped and marked `.insideGlassPanel`
    /// so nested controls never stack glass on glass.
    func glassPanel(cornerRadius: CGFloat = Corner.panel, elevation: GlassElevation = .high) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return environment(\.insideGlassPanel, true)
            .clipShape(shape)
            .modifier(GlassSurface(shape: shape, interactive: false, elevation: elevation))
    }

    func glassSelectable<S: InsettableShape>(_ shape: S = Capsule(), selected: Bool, hovering: Bool = false) -> some View {
        modifier(GlassSelectable(shape: shape, selected: selected, hovering: hovering))
    }

    func nestedSurface<S: InsettableShape>(_ shape: S, role: NestedRole, hovering: Bool = false) -> some View {
        modifier(NestedSurface(shape: shape, role: role, hovering: hovering))
    }

    func chip<S: InsettableShape>(_ shape: S = Capsule(), selected: Bool, hovering: Bool = false) -> some View {
        modifier(Chip(shape: shape, selected: selected, hovering: hovering))
    }

    func dimsWhenDisabled() -> some View { modifier(DimWhenDisabled()) }

    func hudSurface() -> some View {
        glassSurface(RoundedRectangle(cornerRadius: Corner.panel, style: .continuous), elevation: .medium)
    }

    func glassField(width: CGFloat? = nil) -> some View {
        self
            .textFieldStyle(.plain)
            .font(.studioDetail)
            .padding(.horizontal, 12)
            .frame(width: width)
            .frame(height: Hit.small)
            .glassSurface(interactive: true)
    }

    func insetCard(padding: CGFloat = Space.m) -> some View {
        self
            .padding(padding)
            .nestedSurface(RoundedRectangle(cornerRadius: Corner.control, style: .continuous), role: .card)
    }

    func studioAppearance() -> some View { modifier(AppearanceModifier()) }
}

private struct DimWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : Dim.disabled)
    }
}

private struct AppearanceModifier: ViewModifier {
    @AppStorage(GlassKeys.appearance) private var appearance: AppearancePreference = .system
    func body(content: Content) -> some View {
        content
            .onAppear { applySystemOrChosenAppearance() }
            .onChange(of: appearance) { _, next in applySystemOrChosenAppearance(next) }
    }

    private func applySystemOrChosenAppearance(_ value: AppearancePreference? = nil) {
        let pref = value ?? appearance
        NSApp.appearance = pref.nsAppearance
        for window in NSApp.windows {
            window.appearance = pref.nsAppearance
        }
    }
}

// MARK: - Buttons & Switches (Desktudio style)

struct GlassButtonStyle: ButtonStyle {
    enum Prominence { case standard, prominent, destructive }
    enum Size { case small, regular, large }

    var prominence: Prominence = .standard
    var size: Size = .regular

    func makeBody(configuration: Configuration) -> some View {
        GlassButtonBody(configuration: configuration, prominence: prominence, size: size)
    }
}

extension ButtonStyle where Self == GlassButtonStyle {
    static var glassCapsule: GlassButtonStyle { GlassButtonStyle() }
    static func glassCapsule(
        _ prominence: GlassButtonStyle.Prominence = .standard,
        size: GlassButtonStyle.Size = .regular
    ) -> GlassButtonStyle {
        GlassButtonStyle(prominence: prominence, size: size)
    }
}

private struct GlassButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominence: GlassButtonStyle.Prominence
    let size: GlassButtonStyle.Size
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.insideGlassPanel) private var insidePanel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveProminence: GlassButtonStyle.Prominence {
        if prominence == .standard && configuration.role == .destructive {
            return .destructive
        }
        return prominence
    }

    private var font: Font {
        switch size {
        case .small: return .callout.weight(.medium)
        case .regular: return .body.weight(effectiveProminence == .prominent ? .semibold : .medium)
        case .large: return .title3.weight(.semibold)
        }
    }

    private var metrics: (h: CGFloat, height: CGFloat) {
        switch size {
        case .small: return (12, Hit.small)
        case .regular: return (16, Hit.regular)
        case .large: return (24, 46)
        }
    }

    var body: some View {
        configuration.label
            .font(font)
            .lineLimit(1)
            .foregroundStyle(effectiveProminence == .destructive ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
            .padding(.horizontal, metrics.h)
            .frame(minHeight: metrics.height)
            .opacity(isEnabled ? 1 : Dim.disabled)
            .glassSurface(
                interactive: isEnabled,
                elevation: insidePanel ? .none : .low,
                prominent: effectiveProminence == .prominent && isEnabled
            )
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14, extraBounce: 0), value: configuration.isPressed)
    }
}

struct PressScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14, extraBounce: 0), value: configuration.isPressed)
    }
}

struct AccentSwitchStyle: ToggleStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        AccentSwitch(configuration: configuration, compact: compact)
    }
}

private struct AccentSwitch: View {
    let configuration: ToggleStyleConfiguration
    let compact: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.labelsVisibility) private var labelsVisibility
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let env = GlassEnvironment()

    var body: some View {
        if !env.resolver.isSolid {
            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
            .toggleStyle(.switch)
            .controlSize(compact ? .small : .regular)
            .opacity(isEnabled ? 1 : Dim.disabled)
        } else {
            let on = configuration.isOn
            Button {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                if reduceMotion {
                    configuration.isOn.toggle()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.72)) {
                        configuration.isOn.toggle()
                    }
                }
            } label: {
                configuration.label
            }
            .buttonStyle(SwitchButtonStyle(on: on, showsLabel: labelsVisibility != .hidden, compact: compact))
            .opacity(isEnabled ? 1 : Dim.disabled)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) {
                    configuration.label
                }
            }
        }
    }
}

private struct SwitchButtonStyle: ButtonStyle {
    let on: Bool
    let showsLabel: Bool
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 0) {
            if showsLabel {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: Space.m)
            }
            SwitchTrack(on: on, pressed: configuration.isPressed, compact: compact)
        }
        .frame(minHeight: compact ? 24 : Hit.small)
        .contentShape(Rectangle())
    }
}

private struct SwitchTrack: View {
    let on: Bool
    let pressed: Bool
    let compact: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let env = GlassEnvironment()

    var body: some View {
        let r = env.resolver
        let brandSolid = r.isSolid
        let trackW: CGFloat = compact ? 38 : 46
        let trackH: CGFloat = compact ? 22 : 26
        let knobH: CGFloat = compact ? 18 : 22
        let knobW: CGFloat = pressed ? (compact ? 23 : 28) : knobH

        let onFill: AnyShapeStyle = {
            if brandSolid {
                return AnyShapeStyle(BrandSolid.accent(isDark: r.isDark))
            }
            if GlassPalette.isGraphite(for: scheme) {
                return AnyShapeStyle(scheme == .dark ? Color(white: 0.56) : Color(white: 0.22))
            }
            return AnyShapeStyle(Color.accentColor.gradient)
        }()
        let offFill: AnyShapeStyle = brandSolid
            ? AnyShapeStyle((r.isDark ? BrandSolid.citron : BrandSolid.olive).opacity(0.16))
            : AnyShapeStyle(Color.primary.opacity(scheme == .dark ? 0.18 : 0.12))
        let knobFill: Color = brandSolid ? (r.isDark ? BrandSolid.olive : .white) : .white

        ZStack(alignment: on ? .trailing : .leading) {
            Capsule()
                .fill(on ? onFill : offFill)
                .overlay(Capsule().strokeBorder(brandSolid ? (r.isDark ? BrandSolid.citron : BrandSolid.olive).opacity(on ? 0 : 0.22) : Color.primary.opacity(on ? 0 : 0.1), lineWidth: 0.5))
            Capsule()
                .fill(knobFill)
                .overlay(Capsule().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                .frame(width: knobW, height: knobH)
                .padding(2)
        }
        .frame(width: trackW, height: trackH)
        .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: pressed)
    }
}

// MARK: - Segmented Control

struct GlassSegmented<Value: Hashable>: View {
    enum Placement { case floating, inset }
    enum Size { case small, regular }

    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var placement: Placement = .inset
    var size: Size = .regular
    var fill = false

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hPad: CGFloat = size == .small ? (fill ? 6 : 12) : (fill ? 8 : 16)
        let track = HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                segment(option.value, option.title, horizontalPadding: hPad)
            }
        }
        .slidingSelection(selection, in: namespace)
        .environment(\.insideGlassPanel, true)
        .padding(3)

        switch placement {
        case .floating:
            track
                .glassSurface(elevation: .low)
                .environment(\.insideGlassPanel, false)
        case .inset:
            track
                .nestedSurface(Capsule(), role: .track)
        }
    }

    private func segment(_ value: Value, _ title: String, horizontalPadding: CGFloat) -> some View {
        let selected = selection == value
        return Button {
            guard selection != value else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
            if reduceMotion {
                selection = value
            } else {
                withAnimation(Motion.select) { selection = value }
            }
        } label: {
            Text(title)
                .font(size == .small ? .callout.weight(.medium) : .body.weight(.medium))
                .foregroundStyle(selected ? Color.primary : GlassInk.secondary)
                .animation(reduceMotion ? nil : Motion.select, value: selected)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: fill ? .infinity : nil)
                .frame(height: size == .small ? Hit.compact : 32)
                .selectionAnchor(value, in: namespace)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Window Backing & Fitted Scroll

struct StudioWindowBackdrop: View {
    private var glass = GlassEnvironment()

    var body: some View {
        if glass.resolver.isSolid {
            glass.resolver.solidFill
                .ignoresSafeArea()
        } else {
            LiquidGlassWindowBacking()
                .ignoresSafeArea()
        }
    }
}

struct FittedScroll<Content: View>: View {
    var maxHeight: CGFloat = .infinity
    var scrollbarInsets: (top: CGFloat, bottom: CGFloat, trailing: CGFloat) = (12, 12, 4)
    @ViewBuilder var content: Content

    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if abs(height - contentHeight) > 0.5 { contentHeight = height }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlayScrollThumb(top: scrollbarInsets.top, bottom: scrollbarInsets.bottom, trailing: scrollbarInsets.trailing)
        .frame(maxHeight: contentHeight > 1 ? min(contentHeight, maxHeight) : maxHeight)
    }
}

/// Continuous accent-filled slider.
struct GlassSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: String
    var knobSize: CGFloat = 20
    var trackHeight: CGFloat = 6

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragging = false
    private let env = GlassEnvironment()

    private var fraction: CGFloat {
        let span = max(0.0001, range.upperBound - range.lowerBound)
        return CGFloat(min(max((value - range.lowerBound) / span, 0), 1))
    }

    var body: some View {
        let r = env.resolver
        let brandSolid = r.isSolid
        GeometryReader { geo in
            let travel = max(geo.size.width - knobSize, 1)
            let knobX = fraction * travel
            let fillStyle: AnyShapeStyle = brandSolid
                ? AnyShapeStyle(BrandSolid.accent(isDark: r.isDark))
                : (GlassPalette.isGraphite(for: scheme)
                    ? AnyShapeStyle(scheme == .dark ? Color(white: 0.58) : Color(white: 0.24))
                    : AnyShapeStyle(Color.accentColor.gradient))
            let trackColor = brandSolid
                ? (r.isDark ? BrandSolid.citron : BrandSolid.olive).opacity(0.16)
                : Color.primary.opacity(scheme == .dark ? 0.18 : 0.12)
            let knobColor: Color = brandSolid ? (r.isDark ? BrandSolid.darkInk : .white) : .white

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(fillStyle)
                    .frame(width: knobX + knobSize * 0.5, height: trackHeight)

                Circle()
                    .fill(knobColor)
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(dragging ? 0.28 : 0.2), radius: dragging ? 4 : 2, y: 1)
                    .frame(width: knobSize, height: knobSize)
                    .scaleEffect(dragging && !reduceMotion ? 1.12 : 1)
                    .offset(x: knobX)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard isEnabled else { return }
                        dragging = true
                        let t = min(max(Double((g.location.x - knobSize * 0.5) / travel), 0), 1)
                        value = range.lowerBound + t * (range.upperBound - range.lowerBound)
                    }
                    .onEnded { _ in dragging = false }
            )
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: dragging)
        }
        .frame(height: max(Hit.compact, knobSize + 6))
        .opacity(isEnabled ? 1 : Dim.disabled)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((Double(fraction) * 100).rounded()))%")
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) * 0.05
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }
}
