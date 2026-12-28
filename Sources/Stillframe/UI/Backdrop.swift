import AppKit
import SwiftUI

/// Frosted behind-window AppKit backdrop with adaptive light/dark tinting and cached continuous corner masks.
final class FrostedBackdropView: NSVisualEffectView {
    private static var maskCache: [CGFloat: NSImage] = [:]
    private let veilLayer = CALayer()
    private let darkVeilAlpha: CGFloat
    private let lightVeilAlpha: CGFloat

    init(
        frame: NSRect = .zero,
        material: NSVisualEffectView.Material = .hudWindow,
        cornerRadius: CGFloat? = nil,
        darkVeilAlpha: CGFloat = 0.26,
        lightVeilAlpha: CGFloat = 0.22
    ) {
        self.darkVeilAlpha = darkVeilAlpha
        self.lightVeilAlpha = lightVeilAlpha
        super.init(frame: frame)
        self.material = material
        self.blendingMode = .behindWindow
        self.state = .active
        wantsLayer = true
        layer?.cornerCurve = .continuous
        if let cornerRadius {
            layer?.cornerRadius = cornerRadius
            layer?.masksToBounds = true
            maskImage = Self.continuousMaskImage(cornerRadius: cornerRadius)
        }
        layer?.addSublayer(veilLayer)
        syncAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        veilLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncAppearance()
    }

    private func syncAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if reduceTransparency {
            veilLayer.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        } else if isDark {
            veilLayer.backgroundColor = NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: darkVeilAlpha).cgColor
        } else {
            veilLayer.backgroundColor = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: lightVeilAlpha).cgColor
        }
        CATransaction.commit()
    }

    private static func continuousMaskImage(cornerRadius: CGFloat) -> NSImage {
        if let cached = maskCache[cornerRadius] { return cached }
        let edge = cornerRadius * 2 + 2
        let img = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            NSColor.black.setFill()
            path.fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        img.resizingMode = .stretch
        maskCache[cornerRadius] = img
        return img
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var darkVeilAlpha: CGFloat = 0.26
    var lightVeilAlpha: CGFloat = 0.22

    func makeNSView(context: Context) -> FrostedBackdropView {
        FrostedBackdropView(material: material, darkVeilAlpha: darkVeilAlpha, lightVeilAlpha: lightVeilAlpha)
    }

    func updateNSView(_ nsView: FrostedBackdropView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
    }
}

struct GlassMenuEntry {
    let title: String
    let symbol: String?
    let checked: Bool
    let isSeparator: Bool
    let action: @MainActor () -> Void

    init(_ title: String, symbol: String? = nil, checked: Bool = false, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.symbol = symbol
        self.checked = checked
        self.isSeparator = false
        self.action = action
    }

    static let separator = GlassMenuEntry()

    private init() {
        self.title = ""
        self.symbol = nil
        self.checked = false
        self.isSeparator = true
        self.action = {}
    }
}

@MainActor final class MenuAnchorBox {
    weak var anchorView: NSView?

    func popUp(_ entries: [GlassMenuEntry]) {
        guard let anchorView else { return }
        let menu = NSMenu()
        var handlers: [MenuActionHandler] = []
        var chosen: (@MainActor () -> Void)?

        for entry in entries {
            if entry.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let handler = MenuActionHandler { chosen = entry.action }
            handlers.append(handler)
            let item = NSMenuItem(title: entry.title, action: #selector(MenuActionHandler.invoke), keyEquivalent: "")
            item.target = handler
            item.state = entry.checked ? .on : .off
            if let symbol = entry.symbol {
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: entry.title)?
                    .withSymbolConfiguration(.init(pointSize: 13, weight: .regular, scale: .medium))
            }
            menu.addItem(item)
        }
        _ = withExtendedLifetime(handlers) {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: anchorView)
        }
        if let chosen {
            Task { @MainActor in chosen() }
        }
    }
}

struct MenuAnchorRepresentable: NSViewRepresentable {
    let box: MenuAnchorBox

    func makeNSView(context: Context) -> MenuAnchorNSView {
        let view = MenuAnchorNSView()
        box.anchorView = view
        return view
    }

    func updateNSView(_ nsView: MenuAnchorNSView, context: Context) {
        box.anchorView = nsView
    }
}

final class MenuAnchorNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class MenuActionHandler: NSObject {
    let action: @MainActor () -> Void
    init(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @MainActor @objc func invoke() { action() }
}
