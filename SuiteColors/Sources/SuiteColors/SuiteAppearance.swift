import AppKit
import SwiftUI

// MARK: - Suite Glass & Appearance Preferences

public enum GlassPreference: String, CaseIterable, Identifiable, Sendable {
    case glass, solid
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .glass: return "Liquid Glass"
        case .solid: return "Solid"
        }
    }

    public static func resolve(_ raw: String?) -> GlassPreference {
        raw == Self.solid.rawValue ? .solid : .glass
    }

    public static var usesSolidSurface: Bool {
        current == .solid || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    public static var current: GlassPreference {
        resolve(UserDefaults.standard.string(forKey: GlassKeys.style))
    }
}

public enum AppearancePreference: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    public static var current: AppearancePreference {
        AppearancePreference(rawValue: UserDefaults.standard.string(forKey: GlassKeys.appearance) ?? "") ?? .system
    }
}

public enum GlassKeys {
    public static let style = "glassStyle"
    public static let appearance = "appearance"
    public static let didChangeNotification = Notification.Name("com.munasibapurbo.suite.localGlassDidChange")
}

// MARK: - Brand Solid Palette (Default Olive #273C23 / Citron #EFF28B)

public struct BrandSolidPalette: Sendable, Equatable {
    public var olive: Color
    public var citron: Color
    public var lightSurface: Color
    public var lightCard: Color
    public var lightInk: Color
    public var lightSelected: Color
    public var lightSelectedProminent: Color
    public var darkSurface: Color
    public var darkCard: Color
    public var darkInk: Color
    public var darkSelected: Color
    public var darkSelectedProminent: Color

    public init(
        olive: Color = Color(nsColor: NSColor(srgbRed: 39/255, green: 60/255, blue: 35/255, alpha: 1)),
        citron: Color = Color(nsColor: NSColor(srgbRed: 239/255, green: 242/255, blue: 139/255, alpha: 1)),
        lightSurface: Color = Color(nsColor: NSColor(srgbRed: 242/255, green: 244/255, blue: 234/255, alpha: 1)),
        lightCard: Color = Color(nsColor: NSColor(srgbRed: 250/255, green: 251/255, blue: 246/255, alpha: 1)),
        lightInk: Color = Color(nsColor: NSColor(srgbRed: 31/255, green: 48/255, blue: 28/255, alpha: 1)),
        lightSelected: Color = Color(nsColor: NSColor(srgbRed: 226/255, green: 232/255, blue: 168/255, alpha: 1)),
        lightSelectedProminent: Color = Color(nsColor: NSColor(srgbRed: 215/255, green: 223/255, blue: 140/255, alpha: 1)),
        darkSurface: Color = Color(nsColor: NSColor(srgbRed: 32/255, green: 39/255, blue: 30/255, alpha: 1)),
        darkCard: Color = Color(nsColor: NSColor(srgbRed: 43/255, green: 53/255, blue: 40/255, alpha: 1)),
        darkInk: Color = Color(nsColor: NSColor(srgbRed: 239/255, green: 242/255, blue: 230/255, alpha: 1)),
        darkSelected: Color = Color(nsColor: NSColor(srgbRed: 57/255, green: 77/255, blue: 51/255, alpha: 1)),
        darkSelectedProminent: Color = Color(nsColor: NSColor(srgbRed: 70/255, green: 95/255, blue: 62/255, alpha: 1))
    ) {
        self.olive = olive
        self.citron = citron
        self.lightSurface = lightSurface
        self.lightCard = lightCard
        self.lightInk = lightInk
        self.lightSelected = lightSelected
        self.lightSelectedProminent = lightSelectedProminent
        self.darkSurface = darkSurface
        self.darkCard = darkCard
        self.darkInk = darkInk
        self.darkSelected = darkSelected
        self.darkSelectedProminent = darkSelectedProminent
    }

    public static let `default` = BrandSolidPalette()
}

public enum BrandSolid {
    public static let olive = Color(nsColor: NSColor(srgbRed: 39/255, green: 60/255, blue: 35/255, alpha: 1))
    public static let citron = Color(nsColor: NSColor(srgbRed: 239/255, green: 242/255, blue: 139/255, alpha: 1))

    public static let lightSurface = Color(nsColor: NSColor(srgbRed: 242/255, green: 244/255, blue: 234/255, alpha: 1))
    public static let lightCard = Color(nsColor: NSColor(srgbRed: 250/255, green: 251/255, blue: 246/255, alpha: 1))
    public static let lightInk = Color(nsColor: NSColor(srgbRed: 31/255, green: 48/255, blue: 28/255, alpha: 1))
    public static let lightSelected = Color(nsColor: NSColor(srgbRed: 226/255, green: 232/255, blue: 168/255, alpha: 1))
    public static let lightSelectedProminent = Color(nsColor: NSColor(srgbRed: 215/255, green: 223/255, blue: 140/255, alpha: 1))

    public static let darkSurface = Color(nsColor: NSColor(srgbRed: 32/255, green: 39/255, blue: 30/255, alpha: 1))
    public static let darkCard = Color(nsColor: NSColor(srgbRed: 43/255, green: 53/255, blue: 40/255, alpha: 1))
    public static let darkInk = Color(nsColor: NSColor(srgbRed: 239/255, green: 242/255, blue: 230/255, alpha: 1))
    public static let darkSelected = Color(nsColor: NSColor(srgbRed: 57/255, green: 77/255, blue: 51/255, alpha: 1))
    public static let darkSelectedProminent = Color(nsColor: NSColor(srgbRed: 70/255, green: 95/255, blue: 62/255, alpha: 1))

    public static func surface(isDark: Bool, palette: BrandSolidPalette = .default) -> Color {
        isDark ? palette.darkSurface : palette.lightSurface
    }
    public static func card(isDark: Bool, palette: BrandSolidPalette = .default) -> Color {
        isDark ? palette.darkCard : palette.lightCard
    }
    public static func ink(isDark: Bool, palette: BrandSolidPalette = .default) -> Color {
        isDark ? palette.darkInk : palette.lightInk
    }
    public static func selected(isDark: Bool, prominent: Bool = false, palette: BrandSolidPalette = .default) -> Color {
        isDark ? (prominent ? palette.darkSelectedProminent : palette.darkSelected)
               : (prominent ? palette.lightSelectedProminent : palette.lightSelected)
    }
    public static func accent(isDark: Bool, palette: BrandSolidPalette = .default) -> Color {
        isDark ? palette.citron : palette.olive
    }
    public static func onAccent(isDark: Bool, palette: BrandSolidPalette = .default) -> Color {
        isDark ? palette.olive : palette.citron
    }
}

public enum NestedRole: Sendable {
    case card
    case track
    case control
}

public struct GlassResolver: Sendable {
    public let preference: GlassPreference
    public let scheme: ColorScheme
    public let reduceTransparency: Bool
    public let highContrast: Bool
    public let palette: BrandSolidPalette

    public init(
        preference: GlassPreference,
        scheme: ColorScheme,
        reduceTransparency: Bool,
        highContrast: Bool,
        palette: BrandSolidPalette = .default
    ) {
        self.preference = preference
        self.scheme = scheme
        self.reduceTransparency = reduceTransparency
        self.highContrast = highContrast
        self.palette = palette
    }

    public var isSolid: Bool { preference == .solid || reduceTransparency }
    public var isDark: Bool { scheme == .dark }
    public var rimWidth: CGFloat { highContrast ? 1.25 : 0.8 }
    public var solidFill: Color { BrandSolid.surface(isDark: isDark, palette: palette) }
    public var solidStroke: Color { BrandSolid.accent(isDark: isDark, palette: palette).opacity(highContrast ? 0.45 : 0.14) }
    public var primaryInk: Color { isSolid ? BrandSolid.ink(isDark: isDark, palette: palette) : .primary }

    /// Elevated luminous selection pill (or 100% opaque matte brand pill in Solid mode).
    public func selectionTokens(prominent: Bool = false) -> (base: Color, accent: Color, border: LinearGradient, borderWidth: CGFloat, shadowOpacity: Double) {
        let bw: CGFloat = highContrast ? 1.25 : 0.8
        if isSolid {
            if isDark {
                let stroke = palette.citron.opacity(highContrast ? 0.72 : 0.34)
                return (
                    base: BrandSolid.selected(isDark: true, prominent: prominent, palette: palette),
                    accent: .clear,
                    border: LinearGradient(colors: [stroke, stroke], startPoint: .top, endPoint: .bottom),
                    borderWidth: bw,
                    shadowOpacity: 0.16
                )
            }
            let stroke = palette.olive.opacity(highContrast ? 0.55 : 0.24)
            return (
                base: BrandSolid.selected(isDark: false, prominent: prominent, palette: palette),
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

    public func fill(_ role: NestedRole, hovering: Bool = false) -> Color {
        let boost = highContrast ? 0.04 : 0
        if isSolid {
            let accent = BrandSolid.accent(isDark: isDark, palette: palette)
            switch role {
            case .card:
                return BrandSolid.card(isDark: isDark, palette: palette)
            case .track:
                return accent.opacity(0.08 + boost)
            case .control:
                let base: Double = hovering ? (isDark ? 0.14 : 0.11) : (isDark ? 0.08 : 0.06)
                return accent.opacity(base + boost)
            }
        }
        let base: Double
        switch role {
        case .card: base = isDark ? 0.06 : 0.045
        case .track: base = isDark ? 0.08 : 0.06
        case .control: base = hovering ? (isDark ? 0.15 : 0.11) : (isDark ? 0.10 : 0.07)
        }
        return Color.primary.opacity(base + boost)
    }

    public var nestedStroke: Color {
        if isSolid {
            return BrandSolid.accent(isDark: isDark, palette: palette).opacity(highContrast ? 0.40 : 0.12)
        }
        return Color.primary.opacity(highContrast ? 0.45 : (isDark ? 0.12 : 0.09))
    }
}

// MARK: - Suite-Wide Live Appearance Sync

@MainActor
public enum SuiteAppearanceSync {
    public static let notificationName = Notification.Name("com.munasibapurbo.suite.appearanceDidChange")
    private static var isStarted = false
    private static var observer: NSObjectProtocol?
    private static var lastState: (appearance: String, glassStyle: String)?
    private static var onApplied: ((AppearancePreference, GlassPreference) -> Void)?

    public static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MunasibSuite", isDirectory: true)
            .appendingPathComponent("appearance.json")
    }

    public static func start(
        fallbackBundleID: String = "com.munasibapurbo.suite",
        onApplied: ((AppearancePreference, GlassPreference) -> Void)? = nil
    ) {
        self.onApplied = onApplied
        guard !isStarted else { return }
        isStarted = true

        if let saved = readFile() {
            applyState(appearanceRaw: saved.appearance, glassStyleRaw: saved.glassStyle)
        } else {
            lastState = (AppearancePreference.current.rawValue, GlassPreference.current.rawValue)
        }

        let ownID = Bundle.main.bundleIdentifier ?? fallbackBundleID
        observer = DistributedNotificationCenter.default().addObserver(
            forName: notificationName,
            object: nil,
            queue: .main
        ) { note in
            let sender = note.object as? String
            let noteAppearance = note.userInfo?["appearance"] as? String
            let noteGlassStyle = note.userInfo?["glassStyle"] as? String
            Task { @MainActor in
                guard sender != ownID else { return }
                let fileState = readFile()
                guard let nextAppearance = noteAppearance ?? fileState?.appearance,
                      let nextGlassStyle = noteGlassStyle ?? fileState?.glassStyle else { return }
                applyState(appearanceRaw: nextAppearance, glassStyleRaw: nextGlassStyle)
            }
        }
    }

    public static func publish(
        appearance: AppearancePreference? = nil,
        glassStyle: GlassPreference? = nil,
        fallbackBundleID: String = "com.munasibapurbo.suite"
    ) {
        guard isStarted else { return }
        let appRaw = (appearance ?? AppearancePreference.current).rawValue
        let styleRaw = (glassStyle ?? GlassPreference.current).rawValue
        if let lastState, lastState.appearance == appRaw, lastState.glassStyle == styleRaw {
            return
        }
        lastState = (appRaw, styleRaw)
        writeFile(appearance: appRaw, glassStyle: styleRaw)
        DistributedNotificationCenter.default().postNotificationName(
            notificationName,
            object: Bundle.main.bundleIdentifier ?? fallbackBundleID,
            userInfo: ["appearance": appRaw, "glassStyle": styleRaw],
            deliverImmediately: true
        )
    }

    private static func applyState(appearanceRaw: String, glassStyleRaw: String) {
        let appPref = AppearancePreference(rawValue: appearanceRaw) ?? .system
        let stylePref = GlassPreference.resolve(glassStyleRaw)
        lastState = (appPref.rawValue, stylePref.rawValue)

        let defaults = UserDefaults.standard
        var changed = false
        if defaults.string(forKey: GlassKeys.appearance) != appPref.rawValue {
            defaults.set(appPref.rawValue, forKey: GlassKeys.appearance)
            changed = true
        }
        if defaults.string(forKey: GlassKeys.style) != stylePref.rawValue {
            defaults.set(stylePref.rawValue, forKey: GlassKeys.style)
            changed = true
        }
        NSApp.appearance = appPref.nsAppearance
        for window in NSApp.windows {
            window.appearance = appPref.nsAppearance
        }
        onApplied?(appPref, stylePref)
        if changed {
            NotificationCenter.default.post(name: GlassKeys.didChangeNotification, object: nil)
        }
    }

    private static func readFile() -> (appearance: String, glassStyle: String)? {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let appRaw = dict["appearance"],
              let styleRaw = dict["glassStyle"] else {
            return nil
        }
        return (appRaw, styleRaw)
    }

    private static func writeFile(appearance: String, glassStyle: String) {
        guard let url = fileURL else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(
            withJSONObject: ["appearance": appearance, "glassStyle": glassStyle],
            options: [.sortedKeys]
        ) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Native Window-Backing Liquid Glass

@MainActor
public func configureGlassWindowBacking(_ window: NSWindow) {
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true
    if let contentView = window.contentView {
        contentView.wantsLayer = true
        contentView.layer?.isOpaque = false
        contentView.layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
}

/// Native `NSGlassEffectView` window backing that stays composited by WindowServer
/// during drags and resizes (avoids SwiftUI `Color.clear.glassEffect` drag dropout
/// on non-opaque macOS 26 windows).
public struct LiquidGlassWindowBacking: NSViewRepresentable {
    public var cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = 0) {
        self.cornerRadius = cornerRadius
    }

    public func makeNSView(context: Context) -> BackingView {
        let view = BackingView()
        view.cornerRadius = cornerRadius
        return view
    }

    public func updateNSView(_ nsView: BackingView, context: Context) {
        if nsView.cornerRadius != cornerRadius {
            nsView.cornerRadius = cornerRadius
        }
    }

    public final class BackingView: NSGlassEffectView {
        nonisolated(unsafe) private var moveObserver: NSObjectProtocol?
        nonisolated(unsafe) private var resizeObserver: NSObjectProtocol?

        public override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            style = .regular
            tintColor = nil
            wantsLayer = true
            layer?.isOpaque = false
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObservers()
            guard let window else { return }
            configureGlassWindowBacking(window)
            moveObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.needsDisplay = true
                    self?.layoutSubtreeIfNeeded()
                }
            }
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.needsDisplay = true
                    self?.layoutSubtreeIfNeeded()
                }
            }
        }

        private func removeObservers() {
            if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
            if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
            moveObserver = nil
            resizeObserver = nil
        }

        deinit {
            if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
            if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        }
    }
}
