import AppKit
import XCTest
@testable import Stillframe

final class StudioNavigationTests: XCTestCase {
    @MainActor func testStudioHitTargets() async throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = StudioState(defaults: defaults)
        let app = AppController(state: state)
        app.makeStudio()
        let window = try XCTUnwrap(app.studioWindow)
        defer { window.close() }
        window.alphaValue = 0
        window.orderBack(nil)
        let content = try XCTUnwrap(window.contentView)
        try await Task.sleep(for: .milliseconds(200))
        content.layoutSubtreeIfNeeded()
        for (offset, page) in [(74.0, StudioPage.record), (-74.0, .screenshot)] {
            let location = NSPoint(x: content.bounds.midX + offset, y: window.frame.height - 26)
            let control = try XCTUnwrap(content.superview?.hitTest(location) as? NSSegmentedControl)
            let index = try XCTUnwrap(StudioPage.allCases.firstIndex(of: page))
            XCTAssertTrue(control.isEnabled)
            control.selectedSegment = index
            XCTAssertTrue(control.sendAction(control.action, to: control.target))
            try await Task.sleep(for: .milliseconds(120))
            XCTAssertEqual(state.page, page)
        }
        XCTAssertEqual(StudioPage.allCases.map(\.title), ["Screenshot", "Screen Record"])
        state.page = .record
        let control = try XCTUnwrap(window.toolbar?.items.compactMap { $0.view as? NSSegmentedControl }.first)
        XCTAssertEqual(control.selectedSegment, StudioPage.allCases.firstIndex(of: .record))
        state.showingHistory = true
        try sendEscape(to: window)
        XCTAssertFalse(state.showingHistory)
        XCTAssertNotNil(app.studioWindow)
        try sendEscape(to: window)
        XCTAssertNil(app.studioWindow)

        let settings = SettingsWindow(state: state, app: app)
        settings.alphaValue = 0
        settings.orderBack(nil)
        XCTAssertTrue(settings.isVisible)
        try sendEscape(to: settings)
        XCTAssertFalse(settings.isVisible)
    }

    @MainActor private func sendEscape(to window: NSWindow) throws {
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
    }
}
