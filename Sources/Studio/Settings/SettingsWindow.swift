import AppKit
import SwiftUI

/// Standalone Settings window matching Desktudio:
/// 580 × 586, centered at the shared suite top-left `(x, suiteTopY)`, unified empty
/// toolbar for concentric `y = 26 pt` traffic lights, pure native Liquid Glass or Solid.
final class SettingsWindow: DismissibleWindow {
    nonisolated(unsafe) private var glassObserver: NSObjectProtocol?

    init(state: StudioState, app: AppController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 586),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "Still Frame Settings"
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        titlebarSeparatorStyle = .none
        toolbarStyle = .unified
        toolbar = NSToolbar(identifier: "StillframeSettingsToolbar")
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        applyConfiguredAppearance(to: self)

        let root = StandaloneSettingsView(state: state, app: app)
        let host = NSHostingController(rootView: root)
        contentViewController = host
        configureGlassWindowBacking(self)
        setContentSize(NSSize(width: 580, height: 586))
        let screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let suiteTopY = round(screenFrame.minY + (screenFrame.height - 586) * 0.62) + 586
        setFrameOrigin(NSPoint(x: round(screenFrame.midX - frame.width / 2), y: suiteTopY - frame.height))

        glassObserver = NotificationCenter.default.addObserver(
            forName: GlassKeys.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                applyConfiguredAppearance(to: self)
            }
        }
    }

    deinit {
        if let glassObserver { NotificationCenter.default.removeObserver(glassObserver) }
    }
}

private struct StandaloneSettingsView: View {
    @ObservedObject var state: StudioState
    let app: AppController
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(GlassKeys.style) private var glassStyle: GlassPreference = .glass

    var body: some View {
        SettingsPage(state: state, app: app)
            .background {
                StudioWindowBackdrop()
                    .ignoresSafeArea()
            }
            .foregroundStyle(glassStyle == .solid || reduceTransparency ? BrandSolid.ink(isDark: colorScheme == .dark) : .primary)
            .environment(\.insideGlassPanel, true)
            .studioAppearance()
    }
}
