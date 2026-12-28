import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import SwiftUI
import XCTest
@testable import Stillframe

final class AppFlowTests: XCTestCase {
    @MainActor private func pointer(_ type: NSEvent.EventType, _ point: CGPoint, in canvas: EditorCanvas) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [],
                                         timestamp: 0, windowNumber: canvas.window!.windowNumber, context: nil,
                                         eventNumber: 1, clickCount: 1, pressure: 1))
    }

    @MainActor func testRegionDragMarkupResizeAndCustomizableKeyboardExport() throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var shortcuts = ShortcutConfig.default
        shortcuts.set(KeyCombo.cmd("k", keyCode: kVK_ANSI_K), for: .save)
        var functions = FunctionConfig.default
        functions.enabledActions = [.undo, .redo, .copy]

        let doc = MarkupDocument(source: fixture(800, 600))
        let canvas = EditorCanvas(document: doc, presentation: .display, functions: functions, shortcuts: shortcuts, defaults: defaults)
        let window = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 400, height: 300),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close() }
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 20, y: 20), in: canvas))
        canvas.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 220, y: 170), in: canvas))
        XCTAssertEqual(doc.selection, CGRect(x: 40, y: 40, width: 400, height: 300))
        XCTAssertFalse(canvas.tools.actions.isHidden)
        canvas.setTool(.arrow)
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 60, y: 70), in: canvas))
        canvas.mouseDragged(with: try pointer(.leftMouseDragged, CGPoint(x: 150, y: 95), in: canvas))
        canvas.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 170, y: 100), in: canvas))
        XCTAssertEqual(doc.annotations.count, 1)
        XCTAssertEqual(doc.annotations[0].points.last, CGPoint(x: 340, y: 200))
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 220, y: 170), in: canvas))
        canvas.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 210, y: 163), in: canvas))
        XCTAssertEqual(doc.selection?.size, CGSize(width: 380, height: 286))
        var exported: CGImage?
        canvas.onAction = { view, action in if action == .save { exported = try? view.document.rendered() } }
        let customSave = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                       characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: UInt16(kVK_ANSI_K)))
        XCTAssertTrue(window.performKeyEquivalent(with: customSave))
        XCTAssertEqual(exported?.width, 380); XCTAssertEqual(exported?.height, 286)
    }

    @MainActor func testStudioEditorCleanupAndScreenCaptureKitOnOwnWindow() async throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = StudioState(defaults: defaults)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        state.folder = root
        let captureArtifacts = ProcessInfo.processInfo.environment["STILLFRAME_TEST_ARTIFACTS"] != nil
        if captureArtifacts {
            NSApp.appearance = NSAppearance(named: .aqua)
        }
        defer { NSApp.appearance = nil }
        let app = AppController(state: state)
        app.makeStudio()
        let studio = try XCTUnwrap(app.studioWindow)
        NSApp.activate(ignoringOtherApps: true)
        studio.makeKeyAndOrderFront(nil)
        studio.displayIfNeeded()
        if captureArtifacts { studio.appearance = NSAppearance(named: .aqua) }
        try await Task.sleep(nanoseconds: 350_000_000)

        let content = try await SCShareableContent.currentProcess
        if let target = content.windows.first(where: { $0.windowID == CGWindowID(studio.windowNumber) }) {
            let portrait = try await DesktopCapture.window(target)
            XCTAssertGreaterThanOrEqual(portrait.width, Int(studio.frame.width) - 2)
            XCTAssertGreaterThan(portrait.height, 450)
            try writeSnapshot(portrait, "Studio.png")

            state.showingHistory = true
            studio.displayIfNeeded()
            try await Task.sleep(nanoseconds: 340_000_000)
            try writeSnapshot(try await DesktopCapture.window(target), "Library.png")

            let libraryFrame = studio.frame
            app.openSettingsWindow()
            let settingsWin = try XCTUnwrap(app.settingsWindow)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(settingsWin.frame.width, 580)
            XCTAssertEqual(settingsWin.frame.height, 586)
            let settingsContent = try await SCShareableContent.currentProcess
            let target = try XCTUnwrap(settingsContent.windows.first { $0.windowID == CGWindowID(settingsWin.windowNumber) })
            for pane in SettingsPane.allCases {
                state.settingsPane = pane
                if pane == .editor {
                    for group in EditorSettingsGroup.allCases {
                        state.editorGroup = group
                        settingsWin.displayIfNeeded()
                        try await Task.sleep(nanoseconds: 340_000_000)
                        try writeSnapshot(try await DesktopCapture.window(target), "Settings-Editor-\(group.rawValue).png")
                    }
                    state.editorGroup = .actionStrip
                } else {
                    settingsWin.displayIfNeeded()
                    try await Task.sleep(nanoseconds: 340_000_000)
                    try writeSnapshot(try await DesktopCapture.window(target), "Settings-\(pane.rawValue).png")
                }
            }
            state.settingsPane = .export
            state.format = .jpeg
            settingsWin.displayIfNeeded()
            try await Task.sleep(nanoseconds: 300_000_000)
            try writeSnapshot(try await DesktopCapture.window(target), "Settings-Export-JPEG.png")
            state.format = .png
            settingsWin.close()
            state.showingHistory = true
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(studio.frame, libraryFrame)
        }

        // Closing studio tears down heavy view hierarchy and drops back to accessory background policy
        studio.performClose(nil)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(app.studioWindow)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)

        let sample = try XCTUnwrap(ImageFile.load(ImageFile.sampleURL))
        let crop = CGRect(x: 215, y: 120, width: 1400, height: 580)
        app.capture.edit(sample, title: "Alpine light", selection: crop)
        let canvas = try XCTUnwrap(NSApp.windows.compactMap { $0.contentView as? EditorCanvas }.first { $0.window?.isVisible == true })
        XCTAssertTrue(canvas.subviews.contains { !$0.isOpaque && $0 !== canvas.tools.marks })
        let anchorProbe = MenuAnchorNSView(frame: CGRect(x: 0, y: 0, width: 120, height: 28))
        XCTAssertNil(anchorProbe.hitTest(CGPoint(x: 10, y: 10)))
        XCTAssertFalse(anchorProbe.mouseDownCanMoveWindow)
        canvas.setTool(.arrow)
        let box = canvas.viewRect(crop)
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: box.midX - 75, y: box.midY + 45), in: canvas))
        canvas.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: box.midX + 45, y: box.midY - 54), in: canvas))
        try await Task.sleep(nanoseconds: 250_000_000)
        if captureArtifacts {
            let refreshed = try await SCShareableContent.currentProcess
            let target = try XCTUnwrap(refreshed.windows.first { $0.windowID == CGWindowID(canvas.window!.windowNumber) })
            try writeSnapshot(try await DesktopCapture.window(target), "Editor.png")

            // Also capture Dark Mode snapshots across Studio, Settings, Popover, and Editor with Backdrop
            NSApp.appearance = NSAppearance(named: .darkAqua)
            canvas.window?.displayIfNeeded()
            try await Task.sleep(nanoseconds: 550_000_000)
            let darkPlainContent = try await SCShareableContent.currentProcess
            if let darkPlainTarget = darkPlainContent.windows.first(where: { $0.windowID == CGWindowID(canvas.window!.windowNumber) }) {
                try writeSnapshot(try await DesktopCapture.window(darkPlainTarget), "Dark-Editor.png")
            }

            canvas.tools.showBackdropPopover()
            canvas.window?.displayIfNeeded()
            try await Task.sleep(nanoseconds: 320_000_000)
            let darkEditorContent = try await SCShareableContent.currentProcess
            if let darkTarget = darkEditorContent.windows.first(where: { $0.windowID == CGWindowID(canvas.window!.windowNumber) }) {
                try writeSnapshot(try await DesktopCapture.window(darkTarget), "Dark-Editor-Backdrop.png")
            }
            if let popWin = NSApp.windows.first(where: { $0 !== canvas.window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }),
               let popTarget = darkEditorContent.windows.first(where: { $0.windowID == CGWindowID(popWin.windowNumber) }) {
                try writeSnapshot(try await DesktopCapture.window(popTarget), "Dark-BackdropPopover.png")
            }
            canvas.tools.closePopovers()
            canvas.setBackdrop(CanvasBackdrop())

            app.makeStudio()
            if let darkStudio = app.studioWindow {
                state.page = .screenshot
                darkStudio.makeKeyAndOrderFront(nil)
                darkStudio.appearance = NSAppearance(named: .darkAqua)
                darkStudio.displayIfNeeded()
                try await Task.sleep(nanoseconds: 320_000_000)
                let sc = try await SCShareableContent.currentProcess
                if let st = sc.windows.first(where: { $0.windowID == CGWindowID(darkStudio.windowNumber) }) {
                    try writeSnapshot(try await DesktopCapture.window(st), "Dark-Studio.png")
                    app.openSettingsWindow()
                    state.settingsPane = .editor
                    state.editorGroup = .markupTools
                    let darkSettings = try XCTUnwrap(app.settingsWindow)
                    darkSettings.displayIfNeeded()
                    try await Task.sleep(nanoseconds: 320_000_000)
                    let settingsContent = try await SCShareableContent.currentProcess
                    let settings = try XCTUnwrap(settingsContent.windows.first { $0.windowID == CGWindowID(darkSettings.windowNumber) })
                    try writeSnapshot(try await DesktopCapture.window(settings), "Dark-Settings-Editor.png")
                    state.settingsPane = .general
                    try await Task.sleep(for: .milliseconds(330))
                    try writeSnapshot(try await DesktopCapture.window(settings), "Dark-Settings-General.png")
                    darkSettings.close()
                    state.showingHistory = true
                    let file = try ImageFile.save(sample, to: root, format: .jpeg, prefix: "Alpine Light")
                    state.record(file, image: sample)
                    let detail = try XCTUnwrap(sample.cropping(to: crop))
                    state.record(try ImageFile.save(detail, to: root, format: .png, prefix: "Ridgeline"), image: detail)
                    for (appearance, name) in [(NSAppearance.Name.darkAqua, "Dark-Library"), (.aqua, "Light-Library")] {
                        darkStudio.appearance = NSAppearance(named: appearance)
                        try await Task.sleep(for: .milliseconds(420))
                        try writeSnapshot(try await DesktopCapture.window(st), name + ".png")
                    }
                    state.clearHistory()
                }
                darkStudio.performClose(nil)
            }
        }
        canvas.perform(.save)
        let deadline = ContinuousClock.now + .seconds(5)
        while app.capture.active, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(app.capture.active)
        let item = try XCTUnwrap(state.saved.first)
        XCTAssertEqual(item.width, 1400); XCTAssertEqual(item.height, 580)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path))
    }

    @MainActor func testWindowPickerAndInlineText() throws {
        _ = NSApplication.shared
        let source = fixture(480, 360)
        let document = MarkupDocument(source: source)
        let targets = [WindowTarget(id: 9, title: "Front", rect: CGRect(x: 15, y: 15, width: 120, height: 100)),
                       WindowTarget(id: 11, title: "Back", rect: CGRect(x: 0, y: 0, width: 400, height: 340))]
        let picker = EditorCanvas(document: document, presentation: .display, targets: targets, defaults: makeIsolatedDefaults())
        let window = EditorWindow(contentRect: document.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = picker
        var chosen: CGWindowID?
        picker.onWindow = { chosen = $0 }
        picker.mouseDown(with: try pointer(.leftMouseDown, .init(x: 80, y: 40), in: picker))
        XCTAssertEqual(chosen, 9)
        picker.mouseDown(with: try pointer(.leftMouseDown, .init(x: 200, y: 200), in: picker))
        XCTAssertEqual(chosen, 11)

        document.selection = document.bounds
        let editor = EditorCanvas(document: document, presentation: .display, defaults: makeIsolatedDefaults())
        window.contentView = editor
        editor.setTool(.text)
        editor.mouseDown(with: try pointer(.leftMouseDown, .init(x: 40, y: 80), in: editor))
        let field = try XCTUnwrap(editor.subviews.compactMap { $0 as? NSTextField }.first)
        field.stringValue = "Annotated"
        field.currentEditor()?.string = "Annotated"
        editor.finishText()
        XCTAssertEqual(document.annotations.first?.text, "Annotated")
        let rendered = try document.rendered()
        let original = try ImageFile.data(source, as: .png)
        XCTAssertNotEqual(try ImageFile.data(rendered, as: .png), original)
        editor.undoMark(); XCTAssertTrue(document.annotations.isEmpty)
        editor.redoMark(); XCTAssertEqual(document.annotations.count, 1)
    }

    @MainActor func testAutoDetectSnipSelectsWindowScreenOrAreaDrag() throws {
        _ = NSApplication.shared
        let source = fixture(480, 360)
        let targets = [WindowTarget(id: 9, title: "Front", rect: CGRect(x: 40, y: 40, width: 140, height: 120))]

        // 1. Click inside window target -> selects hovered window
        let docWindow = MarkupDocument(source: source)
        let canvasWindow = EditorCanvas(document: docWindow, presentation: .display, targets: targets, autoDetect: true, defaults: makeIsolatedDefaults())
        let host = EditorWindow(contentRect: docWindow.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        defer { host.close() }
        host.contentView = canvasWindow

        var pickedWindow: CGWindowID?
        canvasWindow.onWindow = { pickedWindow = $0 }
        canvasWindow.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 90, y: 90), in: canvasWindow))
        canvasWindow.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 90, y: 90), in: canvasWindow))
        XCTAssertEqual(pickedWindow, 9)
        XCTAssertNil(docWindow.selection)

        // 2. Click outside all window targets -> selects full screen
        let docScreen = MarkupDocument(source: source)
        let canvasScreen = EditorCanvas(document: docScreen, presentation: .display, targets: targets, autoDetect: true, defaults: makeIsolatedDefaults())
        host.contentView = canvasScreen
        var selectedCount = 0
        canvasScreen.onSelection = { _ in selectedCount += 1 }
        canvasScreen.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 320, y: 260), in: canvasScreen))
        canvasScreen.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 320, y: 260), in: canvasScreen))
        XCTAssertEqual(selectedCount, 1)
        XCTAssertEqual(docScreen.selection, docScreen.bounds)

        // 3. Drag >= 4pt starting over a window -> seamlessly switches to Area selection
        let docArea = MarkupDocument(source: source)
        let canvasArea = EditorCanvas(document: docArea, presentation: .display, targets: targets, autoDetect: true, defaults: makeIsolatedDefaults())
        host.contentView = canvasArea
        var draggedWindow: CGWindowID?
        canvasArea.onWindow = { draggedWindow = $0 }
        canvasArea.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 50, y: 50), in: canvasArea))
        canvasArea.mouseDragged(with: try pointer(.leftMouseDragged, CGPoint(x: 210, y: 180), in: canvasArea))
        canvasArea.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 210, y: 180), in: canvasArea))
        XCTAssertNil(draggedWindow)
        XCTAssertEqual(docArea.selection, CGRect(x: 50, y: 50, width: 160, height: 130))
    }

    @MainActor func testSettingsWindowIsNotHiddenOrExcludedDuringCapture() async throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = StudioState(defaults: defaults)
        state.showingHistory = true
        let app = AppController(state: state)
        app.makeStudio()
        let studio = try XCTUnwrap(app.studioWindow)
        defer { studio.close() }

        NSApp.activate(ignoringOtherApps: true)
        studio.makeKeyAndOrderFront(nil)
        studio.displayIfNeeded()
        try await Task.sleep(nanoseconds: 350_000_000)

        let studioID = CGWindowID(studio.windowNumber)
        let pid = ProcessInfo.processInfo.processIdentifier

        // 1. Studio stays visible on Record/Library and only hides on the Screenshot page
        XCTAssertFalse(CaptureSession.shouldHideStudio(for: .record))
        XCTAssertFalse(CaptureSession.shouldHideStudio(for: .screenshot, showingHistory: true))
        XCTAssertTrue(CaptureSession.shouldHideStudio(for: .screenshot))

        app.capture.rememberFocus(hideStudio: CaptureSession.shouldHideStudio(for: state.page, showingHistory: state.showingHistory))
        XCTAssertTrue(studio.isVisible, "Studio Settings window must remain visible when capture starts")
        XCTAssertFalse(app.capture.currentExcludedWindowIDs().contains(studioID),
                       "Studio Settings window must not be excluded from capture")
        app.capture.end()
        XCTAssertTrue(studio.isVisible)

        // 2. Screenshot page still hides while capturing and restores afterwards
        state.page = .screenshot
        app.capture.rememberFocus(hideStudio: CaptureSession.shouldHideStudio(for: state.page, showingHistory: state.showingHistory))
        XCTAssertFalse(studio.isVisible, "Screenshot tab should hide during capture")
        XCTAssertTrue(app.capture.currentExcludedWindowIDs().contains(studioID))
        app.capture.end()
        XCTAssertTrue(studio.isVisible, "Studio window should restore after capture ends")

        // 3. Window filtering keeps Studio Library capturable and eligible as a WindowTarget
        state.showingHistory = true
        studio.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 200_000_000)
        let content = try await SCShareableContent.currentProcess
        let excludedDefault = DesktopCapture.excludedWindows(
            from: content.windows, processID: pid, excludedWindowIDs: [], excludeOwnPopups: false
        )
        XCTAssertFalse(excludedDefault.contains { $0.windowID == studioID })

        let excludedWithPopups = DesktopCapture.excludedWindows(
            from: content.windows, processID: pid, excludedWindowIDs: [], excludeOwnPopups: true
        )
        XCTAssertFalse(excludedWithPopups.contains { $0.windowID == studioID })

        let eligible = DesktopCapture.eligibleWindows(
            from: content.windows, excluding: Set(excludedDefault.map(\.windowID))
        )
        let studioSCWindow = try XCTUnwrap(eligible.first { $0.windowID == studioID })

        let excludedExplicitly = DesktopCapture.excludedWindows(
            from: content.windows, processID: pid, excludedWindowIDs: [studioID], excludeOwnPopups: false
        )
        XCTAssertTrue(excludedExplicitly.contains { $0.windowID == studioID })
        XCTAssertFalse(DesktopCapture.eligibleWindows(from: content.windows, excluding: [studioID]).contains { $0.windowID == studioID })

        let (capturedWithoutOverlay, scaleBefore) = try await DesktopCapture.windowCapture(studioSCWindow)
        XCTAssertEqual(capturedWithoutOverlay.width, Int((studioSCWindow.frame.width * scaleBefore).rounded()))
        XCTAssertEqual(capturedWithoutOverlay.height, Int((studioSCWindow.frame.height * scaleBefore).rounded()))

        let (capturedWithShadow, shadowScale) = try await DesktopCapture.windowCapture(studioSCWindow, windowShadow: true)
        XCTAssertEqual(shadowScale, scaleBefore)
        XCTAssertGreaterThan(capturedWithShadow.width, capturedWithoutOverlay.width)
        XCTAssertGreaterThan(capturedWithShadow.height, capturedWithoutOverlay.height)

        // 4. Desktop-independent window capture still succeeds on Studio Settings even beneath a fullscreen EditorWindow overlay
        let overlay = EditorWindow(contentRect: studio.frame.insetBy(dx: -40, dy: -40),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        overlay.isReleasedWhenClosed = false
        overlay.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        overlay.contentView = EditorCanvas(document: MarkupDocument(source: fixture(320, 240)), presentation: .display, defaults: makeIsolatedDefaults())
        overlay.orderFrontRegardless()
        defer { overlay.close() }
        try await Task.sleep(nanoseconds: 150_000_000)

        let (captured, scaleAfter) = try await DesktopCapture.windowCapture(studioSCWindow)
        XCTAssertEqual(captured.width, capturedWithoutOverlay.width)
        XCTAssertEqual(captured.height, capturedWithoutOverlay.height)
        XCTAssertEqual(scaleAfter, scaleBefore)
        XCTAssertGreaterThanOrEqual(studio.frame.width, 660)
        XCTAssertGreaterThanOrEqual(CGFloat(captured.width) / scaleAfter, 460)
        XCTAssertGreaterThan(captured.height, 450)

        // 5. Popup-layer Stillframe windows are only excluded when excludeOwnPopups is requested
        let popup = NSPanel(contentRect: CGRect(x: 40, y: 40, width: 120, height: 80),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        popup.isReleasedWhenClosed = false
        popup.level = .popUpMenu
        popup.orderFrontRegardless()
        defer { popup.close() }
        try await Task.sleep(nanoseconds: 150_000_000)

        let popupID = CGWindowID(popup.windowNumber)
        let withPopupContent = try await SCShareableContent.currentProcess
        let excludedWhenFalse = DesktopCapture.excludedWindows(
            from: withPopupContent.windows, processID: pid, excludedWindowIDs: [], excludeOwnPopups: false
        )
        let excludedWhenTrue = DesktopCapture.excludedWindows(
            from: withPopupContent.windows, processID: pid, excludedWindowIDs: [], excludeOwnPopups: true
        )
        XCTAssertFalse(excludedWhenFalse.contains { $0.windowID == popupID })
        XCTAssertTrue(excludedWhenTrue.contains { $0.windowID == popupID })
        XCTAssertFalse(excludedWhenTrue.contains { $0.windowID == studioID })
    }

    @MainActor func testSettingsWindowRemainsVisibleAndCapturableDuringLiveDisplayCapture() async throws {
        try XCTSkipUnless(CGPreflightScreenCaptureAccess(), "Screen Recording access is required for DesktopCapture.frames")
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = StudioState(defaults: defaults)
        state.showingHistory = true
        let app = AppController(state: state)
        app.makeStudio()
        let studio = try XCTUnwrap(app.studioWindow)
        defer { studio.close() }

        NSApp.activate(ignoringOtherApps: true)
        studio.makeKeyAndOrderFront(nil)
        studio.displayIfNeeded()
        try await Task.sleep(nanoseconds: 350_000_000)

        let studioID = CGWindowID(studio.windowNumber)

        // 1. DesktopCapture.frames includes the visible Studio/Settings window as a target and candidate
        let (frames, candidates) = try await DesktopCapture.frames(
            mode: .window,
            pointerID: studio.screen?.displayID,
            collectTargets: true
        )
        XCTAssertNotNil(candidates[studioID], "Studio Settings window should be present in DesktopCapture candidates")
        XCTAssertTrue(frames.flatMap(\.targets).contains { $0.id == studioID },
                      "Studio Settings window should be present in window targets")

        // 2. Explicit exclusion still omits a specified window ID (used when Studio hides on Screenshot or popover closes)
        let (filteredFrames, filteredCandidates) = try await DesktopCapture.frames(
            mode: .window,
            pointerID: studio.screen?.displayID,
            collectTargets: true,
            excludedWindowIDs: [studioID]
        )
        XCTAssertNil(filteredCandidates[studioID])
        XCTAssertFalse(filteredFrames.flatMap(\.targets).contains { $0.id == studioID })

        // 3. Starting CaptureSession while in History keeps Studio visible and captures it in targets
        app.capture.start(.window)
        let deadline = ContinuousClock.now + .seconds(5)
        while app.capture.active, ContinuousClock.now < deadline {
            if let overlay = NSApp.windows.compactMap({ $0 as? EditorWindow }).first(where: { $0.isVisible }),
               let canvas = overlay.contentView as? EditorCanvas {
                XCTAssertTrue(studio.isVisible, "Studio window must stay visible when capturing while on Settings")
                let candidate = try XCTUnwrap(candidates[studioID])
                let (captured, _) = try await DesktopCapture.windowCapture(candidate)
                XCTAssertGreaterThanOrEqual(captured.width, Int(studio.frame.width) - 2)
                XCTAssertGreaterThan(captured.height, 450)
                canvas.perform(.cancel)
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        while app.capture.active, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(app.capture.active)
        XCTAssertTrue(studio.isVisible)

        // 4. Starting CaptureSession while on Screenshot still hides Studio while capturing
        state.page = .screenshot
        app.capture.start(.area)
        let hideDeadline = ContinuousClock.now + .seconds(5)
        while app.capture.active, ContinuousClock.now < hideDeadline {
            if let overlay = NSApp.windows.compactMap({ $0 as? EditorWindow }).first(where: { $0.isVisible }),
               let canvas = overlay.contentView as? EditorCanvas {
                XCTAssertFalse(studio.isVisible, "Studio window should hide when capturing from the Screenshot tab")
                canvas.perform(.cancel)
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        while app.capture.active, ContinuousClock.now < hideDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(app.capture.active)
        XCTAssertTrue(studio.isVisible)
    }

    @MainActor func testSingleClickShapeGuardFrostedBackdropAndPinnedPanelSafety() throws {
        _ = NSApplication.shared
        let doc = MarkupDocument(source: fixture(400, 300))
        doc.selection = CGRect(x: 20, y: 20, width: 200, height: 160)
        let canvas = EditorCanvas(document: doc, presentation: .display, defaults: makeIsolatedDefaults())
        let window = EditorWindow(contentRect: CGRect(x: -1000, y: 100, width: 400, height: 300),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close() }

        // Overlay dims unselected pixels more strongly while actively editing a selection
        XCTAssertGreaterThan(
            EditorCanvas.overlayMaskAlpha(hasSelection: true, hasHoverWindow: false),
            EditorCanvas.overlayMaskAlpha(hasSelection: false, hasHoverWindow: true)
        )
        XCTAssertEqual(EditorCanvas.overlayMaskAlpha(hasSelection: true, hasHoverWindow: false), 0.64)

        // Single click without drag using Arrow tool should not append a 0-length phantom annotation
        canvas.setTool(.arrow)
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 80, y: 80), in: canvas))
        canvas.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 80, y: 80), in: canvas))
        XCTAssertTrue(doc.annotations.isEmpty)

        // Single click using Pen should still commit a dot
        canvas.setTool(.pen)
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 90, y: 90), in: canvas))
        canvas.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 90, y: 90), in: canvas))
        XCTAssertEqual(doc.annotations.count, 1)

        // FrostedBackdropView uses behind-window hudWindow translucency with maskImage when cornerRadius is set
        let backdrop = FrostedBackdropView(frame: CGRect(x: 0, y: 0, width: 220, height: 140), cornerRadius: 20)
        XCTAssertEqual(backdrop.material, .hudWindow)
        XCTAssertEqual(backdrop.blendingMode, .behindWindow)
        XCTAssertEqual(backdrop.state, .active)
        XCTAssertNotNil(backdrop.maskImage)

        // Text field editing passes Cmd+Shift+Z through instead of running canvas redo
        canvas.setTool(.text)
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 60, y: 60), in: canvas))
        let redoEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: UInt16(kVK_ANSI_Z)
        ))
        XCTAssertFalse(canvas.handleCommand(redoEvent))
        canvas.finishText(commit: false)

        // PinnedWindow must keep isReleasedWhenClosed = false under ARC
        var closedCallback = false
        let pinned = PinnedWindow(image: fixture(120, 90), onCopy: { _ in }, onSave: { _ in }, onClose: { _ in
            closedCallback = true
        })
        XCTAssertFalse(pinned.isReleasedWhenClosed)
        pinned.cancelOperation(nil)
        _ = closedCallback
        pinned.close()
    }

    @MainActor func testSelectionCrosshairAndShowDimensionsOptions() throws {
        _ = NSApplication.shared
        let source = fixture(800, 600)
        let targets = [WindowTarget(id: 9, title: "Notes", rect: CGRect(x: 40, y: 40, width: 320, height: 240))]

        // 1. Auto-detect Area mode with Crosshair & Show dimensions ON:
        //    Crosshair stays visible even while hovering a window, and during selection drag
        var onFunctions = FunctionConfig.default
        onFunctions.showCrosshair = true
        onFunctions.showSelectionSize = true
        let docOn = MarkupDocument(source: source, logicalScale: 2)
        let canvasOn = EditorCanvas(document: docOn, presentation: .display, targets: targets, autoDetect: true, functions: onFunctions, defaults: makeIsolatedDefaults())
        let windowOn = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 400, height: 300),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        windowOn.isReleasedWhenClosed = false
        windowOn.contentView = canvasOn
        defer { windowOn.close() }
        canvasOn.layoutSubtreeIfNeeded()

        // Hover over window target: crosshair visible AND window dimensions shown
        canvasOn.mouseMoved(with: try pointer(.mouseMoved, CGPoint(x: 60, y: 60), in: canvasOn))
        XCTAssertTrue(canvasOn.isCrosshairVisible)
        XCTAssertEqual(canvasOn.crosshairPoint, CGPoint(x: 60, y: 60))
        XCTAssertFalse(canvasOn.tools.sizePill.isHidden)
        XCTAssertEqual(canvasOn.tools.sizePill.text, "Notes · 320×240")

        // Drag >= 4pt to start Area selection: crosshair tracks drag and sizePill shows selection dimensions
        canvasOn.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 60, y: 60), in: canvasOn))
        canvasOn.mouseDragged(with: try pointer(.leftMouseDragged, CGPoint(x: 160, y: 140), in: canvasOn))
        XCTAssertTrue(canvasOn.isCrosshairVisible)
        XCTAssertEqual(canvasOn.crosshairPoint, CGPoint(x: 160, y: 140))
        XCTAssertFalse(canvasOn.tools.sizePill.isHidden)
        XCTAssertEqual(canvasOn.tools.sizePill.text, "200 × 160")

        // Release mouse: selection committed -> crosshair hides while sizePill stays visible
        canvasOn.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 160, y: 140), in: canvasOn))
        XCTAssertFalse(canvasOn.isCrosshairVisible)
        XCTAssertFalse(canvasOn.tools.sizePill.isHidden)

        // Dragging resize handle brings crosshair back during resize, then hides on mouseUp
        canvasOn.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 160, y: 140), in: canvasOn))
        canvasOn.mouseDragged(with: try pointer(.leftMouseDragged, CGPoint(x: 180, y: 155), in: canvasOn))
        XCTAssertTrue(canvasOn.isCrosshairVisible)
        canvasOn.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 180, y: 155), in: canvasOn))
        XCTAssertFalse(canvasOn.isCrosshairVisible)

        // 2. With Crosshair & Show dimensions OFF:
        //    Crosshair never appears, hover omits dimensions, selection hides sizePill
        var offFunctions = FunctionConfig.default
        offFunctions.showCrosshair = false
        offFunctions.showSelectionSize = false
        let docOff = MarkupDocument(source: source, logicalScale: 2)
        let canvasOff = EditorCanvas(document: docOff, presentation: .display, targets: targets, autoDetect: true, functions: offFunctions, defaults: makeIsolatedDefaults())
        let windowOff = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 400, height: 300),
                                     styleMask: .borderless, backing: .buffered, defer: false)
        windowOff.isReleasedWhenClosed = false
        windowOff.contentView = canvasOff
        defer { windowOff.close() }
        canvasOff.layoutSubtreeIfNeeded()

        canvasOff.mouseMoved(with: try pointer(.mouseMoved, CGPoint(x: 60, y: 60), in: canvasOff))
        XCTAssertFalse(canvasOff.isCrosshairVisible)
        XCTAssertFalse(canvasOff.tools.sizePill.isHidden)
        XCTAssertEqual(canvasOff.tools.sizePill.text, "Notes")

        canvasOff.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 60, y: 60), in: canvasOff))
        canvasOff.mouseDragged(with: try pointer(.leftMouseDragged, CGPoint(x: 160, y: 140), in: canvasOff))
        XCTAssertFalse(canvasOff.isCrosshairVisible)
        XCTAssertTrue(canvasOff.tools.sizePill.isHidden)
        canvasOff.mouseUp(with: try pointer(.leftMouseUp, CGPoint(x: 160, y: 140), in: canvasOff))
        XCTAssertFalse(canvasOff.isCrosshairVisible)
        XCTAssertTrue(canvasOff.tools.sizePill.isHidden)

        // 3. Pure Window mode never shows crosshair even when showCrosshair is true
        let docWin = MarkupDocument(source: source)
        let canvasWin = EditorCanvas(document: docWin, presentation: .display, targets: targets, autoDetect: false, functions: onFunctions, defaults: makeIsolatedDefaults())
        let windowWin = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 400, height: 300),
                                     styleMask: .borderless, backing: .buffered, defer: false)
        windowWin.isReleasedWhenClosed = false
        windowWin.contentView = canvasWin
        defer { windowWin.close() }
        canvasWin.layoutSubtreeIfNeeded()
        canvasWin.mouseMoved(with: try pointer(.mouseMoved, CGPoint(x: 20, y: 20), in: canvasWin))
        XCTAssertFalse(canvasWin.isCrosshairVisible)

        // 4. Downscale-to-1x scales both hover and selection dimensions
        var oneXFunctions = onFunctions
        oneXFunctions.downscaleTo1x = true
        let doc1x = MarkupDocument(source: source, logicalScale: 2)
        let canvas1x = EditorCanvas(document: doc1x, presentation: .display, targets: targets, autoDetect: true, functions: oneXFunctions, defaults: makeIsolatedDefaults())
        let window1x = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 400, height: 300),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        window1x.isReleasedWhenClosed = false
        window1x.contentView = canvas1x
        defer { window1x.close() }
        canvas1x.layoutSubtreeIfNeeded()
        canvas1x.mouseMoved(with: try pointer(.mouseMoved, CGPoint(x: 60, y: 60), in: canvas1x))
        XCTAssertEqual(canvas1x.tools.sizePill.text, "Notes · 160×120")
    }

    @MainActor func testToolIconRightClickSizeMenuAndCommandScrollSizing() throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let doc = MarkupDocument(source: fixture(800, 600), selection: CGRect(x: 40, y: 40, width: 400, height: 300))
        let canvas = EditorCanvas(document: doc, presentation: .display, defaults: defaults)
        let window = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 400, height: 300),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close() }
        canvas.layoutSubtreeIfNeeded()

        // 1. Editable tools expose secondary-click handler; Move (.select) does not
        XCTAssertNil(canvas.tools.toolButton(for: .select)?.onSecondaryClick)
        for tool in MarkTool.editableCases {
            XCTAssertNotNil(canvas.tools.toolButton(for: tool)?.onSecondaryClick, "Missing right-click handler on \(tool)")
        }

        // Right-clicking a standalone ToolButton triggers onSecondaryClick (without blocking on NSMenu.popUp)
        var secondaryTriggered = false
        let probeButton = ToolButton("Probe", symbol: "pencil.tip") {}
        probeButton.onSecondaryClick = { secondaryTriggered = true }
        let rightEvent = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        probeButton.rightMouseDown(with: rightEvent)
        XCTAssertTrue(secondaryTriggered)

        secondaryTriggered = false
        let ctrlClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: .control, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        probeButton.mouseDown(with: ctrlClick)
        XCTAssertTrue(secondaryTriggered)

        // 2. Size menu has live slider + preset widths and updates strokeWidth + defaults
        let rectMenu = canvas.tools.sizeMenu(for: .rectangle)
        let sliderItem = try XCTUnwrap(rectMenu.items.first)
        let slider = try XCTUnwrap(sliderItem.view?.subviews.compactMap { $0 as? NSSlider }.first)
        XCTAssertEqual(slider.minValue, 1)
        XCTAssertEqual(slider.maxValue, 24)
        XCTAssertEqual(slider.doubleValue, 4)

        slider.doubleValue = 9
        _ = slider.target?.perform(slider.action, with: slider)
        XCTAssertEqual(canvas.strokeWidth, 9)

        let preset14 = try XCTUnwrap(rectMenu.items.first { $0.tag == 14 })
        _ = preset14.target?.perform(preset14.action, with: preset14)
        XCTAssertEqual(canvas.strokeWidth, 14)
        XCTAssertEqual(defaults.double(forKey: "strokeWidth"), 14)

        // Custom width persists across new EditorCanvas instances
        let persistedCanvas = EditorCanvas(document: doc, presentation: .display, defaults: defaults)
        XCTAssertEqual(persistedCanvas.strokeWidth, 14)

        // 3. Cmd + Scroll changes strokeWidth (and shows HUD), while bare/Shift scroll does not
        func makeScrollEvent(deltaY: Int32, modifiers: CGEventFlags) throws -> NSEvent {
            let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: deltaY, wheel2: 0, wheel3: 0))
            cg.flags = modifiers
            return try XCTUnwrap(NSEvent(cgEvent: cg))
        }

        canvas.setTool(.pen)
        let beforeShift = canvas.strokeWidth
        canvas.scrollWheel(with: try makeScrollEvent(deltaY: 2, modifiers: .maskShift))
        XCTAssertEqual(canvas.strokeWidth, beforeShift)

        canvas.scrollWheel(with: try makeScrollEvent(deltaY: 2, modifiers: []))
        XCTAssertEqual(canvas.strokeWidth, beforeShift)

        let probe = try makeScrollEvent(deltaY: 1, modifiers: .maskCommand)
        let upDelta: Int32 = probe.isDirectionInvertedFromDevice ? -1 : 1
        canvas.scrollWheel(with: try makeScrollEvent(deltaY: upDelta, modifiers: .maskCommand))
        XCTAssertEqual(canvas.strokeWidth, beforeShift + 1)
        XCTAssertFalse(canvas.tools.hudPill.isHidden)
        XCTAssertEqual(canvas.tools.hudPill.text, "Pen · \(Int(beforeShift + 1)) pt")

        // Repeated Cmd+Scroll clamps cleanly within 1...24
        for _ in 0..<30 {
            canvas.scrollWheel(with: try makeScrollEvent(deltaY: upDelta, modifiers: .maskCommand))
        }
        XCTAssertEqual(canvas.strokeWidth, 24)
        for _ in 0..<30 {
            canvas.scrollWheel(with: try makeScrollEvent(deltaY: -upDelta, modifiers: .maskCommand))
        }
        XCTAssertEqual(canvas.strokeWidth, 1)

        // Live resize while typing inline text preserves textField and updates font size
        canvas.setTool(.text)
        canvas.mouseDown(with: try pointer(.leftMouseDown, CGPoint(x: 60, y: 60), in: canvas))
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        let initialFontSize = try XCTUnwrap(field.font?.pointSize)
        canvas.setWidth(20, keepTextEditing: true, showHUD: true)
        XCTAssertTrue(field.superview === canvas)
        XCTAssertGreaterThan(try XCTUnwrap(field.font?.pointSize), initialFontSize)
        canvas.finishText(commit: false)
    }

    @MainActor func testLatestCaptureCardContextMenuHostsCleanly() async throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let url = try ImageFile.save(fixture(), to: root, format: .png)
        let state = StudioState(defaults: defaults)
        state.showingHistory = true
        state.record(url, image: fixture())
        let app = AppController(state: state)
        app.makeStudio()
        let studio = try XCTUnwrap(app.studioWindow)
        defer { studio.close() }
        NSApp.activate(ignoringOtherApps: true)
        studio.makeKeyAndOrderFront(nil)
        studio.displayIfNeeded()
        try await Task.sleep(nanoseconds: 250_000_000)
        let contentView = try XCTUnwrap(studio.contentView)
        contentView.layoutSubtreeIfNeeded()

        var resolvedMenu: NSMenu?
        let previewMaxX = max(120, contentView.bounds.width - 60)
        let previewMaxY = max(120, contentView.bounds.height - 60)
        outer: for y in stride(from: 90.0, through: previewMaxY, by: 20.0) {
            for x in stride(from: 90.0, through: previewMaxX, by: 20.0) {
                let point = CGPoint(x: x, y: y)
                guard let rightClick = NSEvent.mouseEvent(
                    with: .rightMouseDown,
                    location: contentView.convert(point, to: nil),
                    modifierFlags: [],
                    timestamp: 0,
                    windowNumber: studio.windowNumber,
                    context: nil,
                    eventNumber: 1,
                    clickCount: 1,
                    pressure: 1
                ), let hit = contentView.hitTest(point) else { continue }
                var responder: NSResponder? = hit
                while let current = responder {
                    if let view = current as? NSView, let candidate = view.menu(for: rightClick),
                       candidate.items.contains(where: { $0.title == "Reveal in Finder" }) {
                        resolvedMenu = candidate
                        break outer
                    }
                    responder = current.nextResponder
                }
            }
        }
        let menu = try XCTUnwrap(resolvedMenu)
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(titles, ["Edit", "Copy", "Pin", "Reveal in Finder", "Remove from Library", "Delete"])
    }

    @MainActor func testContextMenuOnlyMenuBarReflectsEnabledItems() throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = StudioState(defaults: defaults)
        XCTAssertEqual(state.functions.menuBarClick, .menu)
        XCTAssertEqual(state.functions.menuBarRightClick, .menu)

        let app = AppController(state: state)
        let defaultTitles = app.buildContextMenu().items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(defaultTitles, [
            "Capture", "Scrolling Capture", "Recognize Text",
            "Record Screen", "Studio", "Library", "Settings", "Quit Still Frame"
        ])

        state.functions.toggleMenuBarCaptureItem(.scroll)
        state.functions.toggleMenuBarCaptureItem(.ocr)
        state.functions.toggleMenuBarCaptureItem(.previous)
        let customTitles = app.buildContextMenu().items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(customTitles, [
            "Capture", "Previous Area",
            "Record Screen", "Studio", "Library", "Settings", "Quit Still Frame"
        ])
    }

    private func writeSnapshot(_ image: CGImage, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["STILLFRAME_TEST_ARTIFACTS"] else { return }
        let destination = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try ImageFile.data(image, as: .png).write(to: destination.appendingPathComponent(name))
    }

    @MainActor func testQuickAccessOverlayPinnedEditAndURLSchemeRouting() async throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = StudioState(defaults: defaults)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        state.folder = root

        let app = AppController(state: state)
        defer {
            app.quickAccess.dismissAll()
            app.studioWindow?.performClose(nil)
        }

        app.quickAccess.present(fixture(160, 120), title: "Quick 1", logicalScale: 2)
        XCTAssertEqual(app.quickAccess.activeCount, 1)
        for i in 2...5 {
            app.quickAccess.present(fixture(160, 120), title: "Quick \(i)")
        }
        XCTAssertEqual(app.quickAccess.activeCount, 4)
        app.quickAccess.dismissAll()
        XCTAssertEqual(app.quickAccess.activeCount, 0)

        let pin = PinnedWindow(
            image: fixture(200, 120),
            logicalScale: 2,
            onCopy: { _ in },
            onSave: { _ in },
            onEdit: { _, _ in },
            onClose: { $0.close() }
        )
        XCTAssertEqual(pin.frame.size.width, 100, accuracy: 1)
        pin.orderBack(nil)
        pin.displayIfNeeded()
        XCTAssertFalse(pin.isOpaque)
        pin.close()

        XCTAssertTrue(app.handleIncomingURL(URL(string: "stillframe://library")!))
        XCTAssertTrue(state.showingHistory)
        XCTAssertTrue(app.handleIncomingURL(URL(string: "stillframe://record")!))
        XCTAssertEqual(state.page, .record)
        XCTAssertTrue(app.handleIncomingURL(URL(string: "stillframe://settings")!))
        XCTAssertNotNil(app.settingsWindow)
        app.settingsWindow?.close()
        XCTAssertTrue(app.handleIncomingURL(URL(string: "stillframe://menubar")!))
        XCTAssertEqual(state.page, .screenshot)
        XCTAssertTrue(app.handleIncomingURL(URL(string: "stillframe://studio")!))
        XCTAssertEqual(state.page, .screenshot)
        XCTAssertFalse(app.handleIncomingURL(URL(string: "https://example.com")!))

        if CGPreflightScreenCaptureAccess(),
           let content = try? await SCShareableContent.currentProcess {
            let excluded = DesktopCapture.excludedWindows(
                from: content.windows,
                processID: getpid(),
                excludedWindowIDs: [],
                excludeOwnPopups: true,
                hideDesktopIcons: true,
                cleanWallpaper: true
            )
            if let studioNum = app.studioWindow?.windowNumber {
                XCTAssertFalse(excluded.contains { $0.windowID == CGWindowID(studioNum) })
            }
        }
    }

    @MainActor func testHandleReopenRaisesLastActiveWindowAndFallsBackToStudio() throws {
        _ = NSApplication.shared
        let suite = "StillframeTests.reopen.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = StudioState(defaults: defaults)
        let app = AppController(state: state)

        // 1. With no windows open, reopen opens StudioWindow.
        let opened = app.handleReopen()
        XCTAssertTrue(opened === app.studioWindow)
        let studio = try XCTUnwrap(app.studioWindow)
        studio.alphaValue = 0

        // 2. Opening Settings makes Settings the MRU target (not Studio).
        app.openSettingsWindow()
        let settings = try XCTUnwrap(app.settingsWindow)
        settings.alphaValue = 0
        XCTAssertTrue(app.bestReopenWindow() === settings)
        XCTAssertTrue(app.handleReopen() === settings)

        // 3. Opening RecordingEditorWindow makes it the MRU target even when Studio exists.
        let project = RecordingProject(title: "Test", duration: 2.0, width: 640, height: 360, trimEnd: 2.0)
        app.openRecordingWindow(project: project)
        let recWin = try XCTUnwrap(app.bestReopenWindow() as? RecordingEditorWindow)
        recWin.alphaValue = 0
        XCTAssertTrue(app.handleReopen() === recWin)

        // 4. Miniaturized RecordingEditorWindow is still chosen and deminiaturized.
        recWin.miniaturize(nil)
        let reopenedRec = app.handleReopen()
        XCTAssertTrue(reopenedRec === recWin)

        // 5. Closing RecordingEditorWindow falls back to Settings (next in MRU), then Studio.
        recWin.close()
        XCTAssertTrue(app.bestReopenWindow() === settings)
        settings.close()
        XCTAssertTrue(app.bestReopenWindow() === studio)
        studio.close()
        XCTAssertNil(app.bestReopenWindow())
    }
}
