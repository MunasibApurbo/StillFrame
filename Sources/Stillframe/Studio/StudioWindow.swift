import AppKit
import Combine

/// Keep the page switcher in the native toolbar so it owns clicks in the title bar.
final class StudioWindow: DismissibleWindow, NSToolbarDelegate {
    private static let pagesID = NSToolbarItem.Identifier("StillframePages")
    private static let historyID = NSToolbarItem.Identifier("StillframeHistory")
    private static let settingsID = NSToolbarItem.Identifier("StillframeSettings")
    private let state: StudioState
    private let settings: () -> Void
    private var observation: AnyCancellable?
    private let pages = NSSegmentedControl(labels: StudioPage.allCases.map(\.title),
                                           trackingMode: .selectOne, target: nil, action: nil)

    init(size: CGSize, state: StudioState, settings: @escaping () -> Void) {
        self.state = state
        self.settings = settings
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "Still Frame"
        titleVisibility = .hidden
        toolbarStyle = .unified
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        pages.target = self
        pages.action = #selector(changePage)
        pages.controlSize = .large
        pages.segmentStyle = .automatic
        pages.setAccessibilityLabel("Studio pages")
        for (index, page) in StudioPage.allCases.enumerated() {
            pages.setWidth(146, forSegment: index)
            pages.setImage(NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil), forSegment: index)
        }
        observation = state.$page.sink { [weak self] page in
            self?.pages.selectedSegment = StudioPage.allCases.firstIndex(of: page) ?? 0
        }
        let bar = NSToolbar(identifier: "StillframeStudioToolbar")
        bar.delegate = self
        bar.displayMode = .iconOnly
        bar.centeredItemIdentifiers = [Self.pagesID]
        toolbar = bar
    }

    @objc private func changePage() {
        guard StudioPage.allCases.indices.contains(pages.selectedSegment) else { return }
        state.page = StudioPage.allCases[pages.selectedSegment]
    }

    @objc private func showHistory() { state.showingHistory.toggle() }

    override func dismiss() {
        if state.showingHistory { state.showingHistory = false }
        else { super.dismiss() }
    }

    @objc private func openSettings() { settings() }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.pagesID, .flexibleSpace, Self.historyID, Self.settingsID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        if id == Self.pagesID {
            item.label = "Pages"
            item.view = pages
            item.isBordered = false
        } else if id == Self.historyID {
            item.label = "History"
            item.toolTip = "Saved screenshots and recordings"
            let btn = AnimatedToolbarButton(symbol: "clock.arrow.circlepath", label: "History", target: self, action: #selector(showHistory))
            item.view = btn
            item.isBordered = true
        } else {
            item.label = "Settings"
            item.toolTip = "Settings (⌘,)"
            let btn = AnimatedToolbarButton(symbol: "gearshape", label: "Settings", target: self, action: #selector(openSettings))
            item.view = btn
            item.isBordered = true
        }
        return item
    }
}

private final class AnimatedToolbarButton: NSButton {
    private let symbolName: String
    private let iconView = NSImageView()

    init(symbol: String, label: String, target: AnyObject, action: Selector) {
        self.symbolName = symbol
        // Toolbar / header chrome icons: canonical 14 pt, .medium, .scale(.medium), 30x30 pt hit frame.
        super.init(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
        title = ""
        image = nil
        isBordered = false
        focusRingType = .none
        self.target = target
        self.action = action
        setAccessibilityLabel(label)
        toolTip = label
        wantsLayer = true
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium, scale: .medium))
        iconView.imageScaling = .scaleNone
        iconView.imageAlignment = .alignCenter
        iconView.wantsLayer = true
        addSubview(iconView)
        syncTint()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 30, height: 30) }

    override func layout() {
        super.layout()
        iconView.frame = bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncTint()
    }

    private func syncTint() {
        iconView.contentTintColor = .labelColor
    }

    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        if window?.isVisible == true {
            SymbolMotion.triggerAction(symbol: symbolName, on: iconView)
        }
        return super.sendAction(action, to: target)
    }
}

/// Escape dismisses utility windows. Text fields, sheets and full screen retain
/// their native cancellation behavior. ShortcutRecorder consumes Escape first.
class DismissibleWindow: NSWindow {
    func dismiss() { performClose(nil) }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty,
           attachedSheet == nil, !styleMask.contains(.fullScreen),
           !(firstResponder is NSTextView) {
            dismiss()
            return
        }
        super.sendEvent(event)
    }
}
