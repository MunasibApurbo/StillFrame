import AppKit
import SwiftUI
import Symbols

/// Fast, one-shot semantic motion profile matching each SF Symbol's physical meaning.
/// Shared across Still Frame and Desktudio: one-shot semantic motion strictly on click/activation.
public enum SymbolMotion: Equatable, Sendable {
    case turnClockwise
    case turnCounterClockwise
    case dialKnob
    case scrollVertical
    case launchTopRight
    case liftUp
    case pressDown
    case nudgeLeft
    case nudgeRight
    case sketchStroke
    case shutterPulse
    case glowBreath
    case rippleWave
    case compressInward
    case splitVertical
    case splitHorizontal
    case quarterTurn
    case flipHalf
    case trashShake
    case linkTilt
    case tapClick
    case confirmPop
    case subtleLift

    public static func classify(_ symbol: String) -> SymbolMotion {
        switch symbol {
        case "gearshape", "gearshape.fill", "timer", "clock", "clock.arrow.circlepath",
             "arrow.clockwise", "arrow.2.squarepath", "arrow.uturn.forward", "dice":
            return .turnClockwise
        case "arrow.counterclockwise", "arrow.counterclockwise.circle",
             "arrow.uturn.backward", "arrow.uturn.backward.circle":
            return .turnCounterClockwise
        case "dial.medium", "gauge.with.needle",
             "gauge.with.dots.needle.50percent", "gauge.with.dots.needle.67percent":
            return .dialKnob
        case "arrow.up.and.down", "arrow.up.arrow.down",
             "arrow.up.and.down.text.horizontal", "chevron.up.chevron.down":
            return .scrollVertical
        case "arrow.up.right", "arrow.up.forward.square":
            return .launchTopRight
        case "arrow.up", "square.and.arrow.up", "doc.badge.arrow.up",
             "chevron.up", "selection.pin.in.out":
            return .liftUp
        case "arrow.down", "arrow.down.to.line", "arrow.down.to.line.compact",
             "square.and.arrow.down", "arrow.down.circle", "chevron.down",
             "printer", "pin":
            return .pressDown
        case "chevron.left":
            return .nudgeLeft
        case "chevron.right":
            return .nudgeRight
        case "pencil", "pencil.tip", "highlighter", "square.and.pencil", "pencil.and.outline":
            return .sketchStroke
        case "viewfinder", "scope", "record.circle", "stop.circle.fill", "stop.fill", "circle.fill",
             "text.viewfinder", "magnifyingglass", "magnifyingglass.circle",
             "sparkle.magnifyingglass", "eye.slash", "checkerboard.rectangle",
             "drop.halffull", "aqi.medium", "viewfinder.circle", "shadow",
             "lock.fill", "power", "exclamationmark.triangle", "exclamationmark.triangle.fill",
             "photo.on.rectangle.angled", "hand.raised", "play", "pause",
             "play.fill", "pause.fill", "pause.circle", "play.circle":
            return .shutterPulse
        case "lamp.desk", "lamp.desk.fill", "light.max",
             "sun.min", "sun.max", "sun.max.fill", "sun.horizon.fill",
             "sunrise.fill", "moon", "moon.stars.fill", "sparkles", "zzz":
            return .glowBreath
        case "waveform", "waveform.path.ecg", "speaker.wave.2", "speaker.wave.2.fill",
             "speaker.wave.1.fill", "speaker.slash", "speaker.slash.fill",
             "antenna.radiowaves.left.and.right", "dot.radiowaves.left.and.right",
             "light.beacon.max", "ellipsis", "paintpalette", "keyboard",
             "tv.and.mediabox", "chart.bar.fill", "slider.horizontal.3",
             "line.3.horizontal.decrease", "wand.and.sparkles", "wand.and.stars":
            return .rippleWave
        case "arrow.down.right.and.arrow.up.left":
            return .compressInward
        case "rectangle.split.1x2":
            return .splitVertical
        case "rectangle.split.2x1":
            return .splitHorizontal
        case "xmark", "xmark.circle", "xmark.circle.fill", "plus", "minus.circle":
            return .quarterTurn
        case "circle.lefthalf.filled", "circle.righthalf.filled":
            return .flipHalf
        case "trash":
            return .trashShake
        case "link", "link.badge.plus", "ruler":
            return .linkTilt
        case "cursorarrow", "cursorarrow.click", "cursorarrow.click.2",
             "computermouse", "hand.tap", "pawprint":
            return .tapClick
        case "checkmark", "checkmark.circle", "checkmark.circle.fill", "heart", "heart.fill":
            return .confirmPop
        default:
            return .subtleLift
        }
    }

    @MainActor
    public static func triggerAction(symbol: String, on imageView: NSImageView) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        triggerEffect(classify(symbol), on: imageView, fast: true)
    }

    @MainActor
    private static func triggerEffect(_ kind: SymbolMotion, on imageView: NSImageView, fast: Bool) {
        let spd: Double = fast ? 2.4 : 2.0
        switch kind {
        case .turnClockwise, .quarterTurn, .flipHalf:
            imageView.addSymbolEffect(.rotate.clockwise.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .turnCounterClockwise:
            imageView.addSymbolEffect(.rotate.counterClockwise.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .dialKnob:
            imageView.addSymbolEffect(.wiggle.clockwise.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .scrollVertical, .splitVertical:
            imageView.addSymbolEffect(.wiggle.up.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .launchTopRight:
            imageView.addSymbolEffect(.wiggle.custom(angle: -.pi / 4), options: .nonRepeating.speed(spd), animated: true)
        case .liftUp, .confirmPop, .subtleLift:
            imageView.addSymbolEffect(.bounce.up.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .pressDown, .tapClick:
            imageView.addSymbolEffect(.bounce.down.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .nudgeLeft:
            imageView.addSymbolEffect(.wiggle.left.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .nudgeRight, .splitHorizontal:
            imageView.addSymbolEffect(.wiggle.right.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .sketchStroke:
            imageView.addSymbolEffect(.wiggle.custom(angle: -0.32).byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .shutterPulse:
            imageView.addSymbolEffect(.pulse.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .glowBreath:
            imageView.addSymbolEffect(.breathe.pulse.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .rippleWave:
            imageView.addSymbolEffect(.variableColor.iterative.dimInactiveLayers, options: .nonRepeating.speed(spd + 0.3), animated: true)
        case .compressInward:
            imageView.addSymbolEffect(.wiggle.backward.byLayer, options: .nonRepeating.speed(spd), animated: true)
        case .trashShake:
            imageView.addSymbolEffect(.wiggle.clockwise.byLayer, options: .nonRepeating.speed(spd + 0.2), animated: true)
        case .linkTilt:
            imageView.addSymbolEffect(.wiggle.forward.byLayer, options: .nonRepeating.speed(spd), animated: true)
        }
    }
}

/// Applies one fast, non-repeating semantic SF Symbol effect strictly on click/activation.
public struct SemanticSymbolEffectModifier: ViewModifier {
    public let kind: SymbolMotion
    public let trigger: Int
    public let reduceMotion: Bool

    public init(kind: SymbolMotion, trigger: Int, reduceMotion: Bool) {
        self.kind = kind
        self.trigger = trigger
        self.reduceMotion = reduceMotion
    }

    private var tick: Int { reduceMotion ? 0 : trigger }

    @ViewBuilder
    public func body(content: Content) -> some View {
        switch kind {
        case .turnClockwise, .quarterTurn, .flipHalf:
            content.symbolEffect(.rotate.clockwise.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .turnCounterClockwise:
            content.symbolEffect(.rotate.counterClockwise.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .dialKnob:
            content.symbolEffect(.wiggle.clockwise.byLayer, options: .nonRepeating.speed(2.1), value: tick)
        case .scrollVertical, .splitVertical:
            content.symbolEffect(.wiggle.up.byLayer, options: .nonRepeating.speed(2.1), value: tick)
        case .launchTopRight:
            content.symbolEffect(.wiggle.custom(angle: -.pi / 4), options: .nonRepeating.speed(2.2), value: tick)
        case .liftUp, .confirmPop, .subtleLift:
            content.symbolEffect(.bounce.up.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .pressDown, .tapClick:
            content.symbolEffect(.bounce.down.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .nudgeLeft:
            content.symbolEffect(.wiggle.left.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .nudgeRight, .splitHorizontal:
            content.symbolEffect(.wiggle.right.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .sketchStroke:
            content.symbolEffect(.wiggle.custom(angle: -0.32).byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .shutterPulse:
            content.symbolEffect(.pulse.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .glowBreath:
            content.symbolEffect(.breathe.pulse.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .rippleWave:
            content.symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .nonRepeating.speed(2.5), value: tick)
        case .compressInward:
            content.symbolEffect(.wiggle.backward.byLayer, options: .nonRepeating.speed(2.2), value: tick)
        case .trashShake:
            content.symbolEffect(.wiggle.clockwise.byLayer, options: .nonRepeating.speed(2.3), value: tick)
        case .linkTilt:
            content.symbolEffect(.wiggle.forward.byLayer, options: .nonRepeating.speed(2.1), value: tick)
        }
    }
}

public struct HoverSymbol: View {
    public let systemName: String
    public var font: Font
    public var active: Bool
    public let hoverTick: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var activationTick = 0

    public init(
        systemName: String,
        size: CGFloat = 12,
        weight: Font.Weight = .semibold,
        active: Bool = false,
        hoverTick: Int = 0
    ) {
        self.systemName = systemName
        self.font = .system(size: size, weight: weight)
        self.active = active
        self.hoverTick = hoverTick
    }

    public init(
        systemName: String,
        font: Font,
        active: Bool = false,
        hoverTick: Int = 0
    ) {
        self.systemName = systemName
        self.font = font
        self.active = active
        self.hoverTick = hoverTick
    }

    private var motion: SymbolMotion { SymbolMotion.classify(systemName) }

    public var body: some View {
        Image(systemName: systemName)
            .font(font)
            .imageScale(.medium)
            .contentTransition(.symbolEffect(.replace.magic(fallback: .replace)))
            .modifier(
                SemanticSymbolEffectModifier(
                    kind: motion,
                    trigger: hoverTick + activationTick,
                    reduceMotion: reduceMotion
                )
            )
            .onChange(of: active) { _, nowActive in
                if nowActive && !reduceMotion { activationTick += 1 }
            }
    }
}

public struct HoverLabel: View {
    public let title: String
    public let systemImage: String
    public var size: CGFloat
    public var weight: Font.Weight
    public var spacing: CGFloat
    public var trigger: Int

    public init(
        title: String,
        systemImage: String,
        size: CGFloat = 12,
        weight: Font.Weight = .semibold,
        spacing: CGFloat = 6,
        trigger: Int = 0
    ) {
        self.title = title
        self.systemImage = systemImage
        self.size = size
        self.weight = weight
        self.spacing = spacing
        self.trigger = trigger
    }

    public var body: some View {
        HStack(spacing: spacing) {
            HoverSymbol(
                systemName: systemImage,
                size: size,
                weight: weight,
                hoverTick: trigger
            )
            Text(title)
        }
    }
}
