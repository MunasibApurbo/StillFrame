import AppKit
import SwiftUI

// MARK: - Canonical Suite Layout & Typography Tokens

public enum Corner {
    public static let panel: CGFloat = 22
    public static let control: CGFloat = 14
    public static let inner: CGFloat = 10
}

public enum Space {
    /// Unified toolbar buttons end at x = 80 and are centered at y = 26.
    public static let toolbarLeading: CGFloat = 80 + l
    public static let toolbarTop: CGFloat = 26 - Hit.bar / 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 20
    public static let panel: CGFloat = 14
    public static let edge: CGFloat = 20
    public static let row: CGFloat = 10
}

public enum Hit {
    public static let compact: CGFloat = 28
    public static let small: CGFloat = 30
    public static let toolbar: CGFloat = 30
    public static let regular: CGFloat = 34
    public static let bar: CGFloat = 34
    public static let row: CGFloat = 40
}

/// Canonical SF Symbol metrics shared by Still Frame and Desktudio.
public enum SuiteIcon {
    public static let settingsSymbol = "gearshape"
    public static let toolbar: CGFloat = 14
    public static let toolbarFrame: CGFloat = Hit.toolbar
    public static let sidebar: CGFloat = 13.5
    public static let control: CGFloat = 13
    public static let row: CGFloat = 13.5
    public static let rowFrame: CGFloat = 18
    public static let menu: CGFloat = 13
    public static let hud: CGFloat = 14
    public static let checkmark: CGFloat = 12
    public static let chevron: CGFloat = 9.5
    public static let emptyState: CGFloat = 28

    public static func toolbarConfig() -> NSImage.SymbolConfiguration {
        NSImage.SymbolConfiguration(pointSize: toolbar, weight: .medium, scale: .medium)
    }

    public static func controlConfig() -> NSImage.SymbolConfiguration {
        NSImage.SymbolConfiguration(pointSize: control, weight: .medium, scale: .medium)
    }

    public static func menuConfig() -> NSImage.SymbolConfiguration {
        NSImage.SymbolConfiguration(pointSize: menu, weight: .regular, scale: .medium)
    }

    public static func hudConfig() -> NSImage.SymbolConfiguration {
        NSImage.SymbolConfiguration(pointSize: hud, weight: .medium, scale: .medium)
    }
}

public enum GlassInk {
    public static let secondary = Color.primary.opacity(0.72)
}

public enum Motion {
    public static let select = Animation.spring(duration: 0.32, bounce: 0.1)
    public static let swap = Animation.smooth(duration: 0.26)
}

public enum Dim {
    public static let disabled: Double = 0.45
}

public extension Font {
    static let studioTitle = Font.title3.weight(.semibold)
    static let studioHeading = Font.headline
    static let studioBody = Font.body
    static let studioDetail = Font.callout
    static let studioMeta = Font.subheadline
}
