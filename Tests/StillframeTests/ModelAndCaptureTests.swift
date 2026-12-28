import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Stillframe

final class ModelAndCaptureTests: XCTestCase {
    func testRetinaCropAndAnnotationsUseTopLeftSourcePixels() throws {
        let doc = MarkupDocument(source: fixture(), selection: CGRect(x: 10, y: 15, width: 50, height: 30))
        let plain = try doc.rendered()
        XCTAssertEqual(plain.width, 50); XCTAssertEqual(plain.height, 30)
        XCTAssertEqual(pixel(plain, x: 4, y: 0), [255, 0, 0, 255])
        XCTAssertEqual(pixel(plain, x: 4, y: 29), [0, 0, 255, 255])
        let white = Ink.palette.first { $0.name == "White" }!
        doc.append(Annotation(tool: .line, points: [.init(x: 14, y: 19), .init(x: 40, y: 19)], ink: white, width: 3))
        let marked = try doc.rendered()
        XCTAssertEqual(pixel(marked, x: 12, y: 4), [255, 255, 255, 255])
        XCTAssertEqual(pixel(marked, x: 12, y: 25), [0, 0, 255, 255])
        doc.undo()
        XCTAssertEqual(pixel(try doc.rendered(), x: 12, y: 4), [255, 0, 0, 255])
        doc.redo()
        XCTAssertEqual(pixel(try doc.rendered(), x: 12, y: 4), [255, 255, 255, 255])
    }

    func testBlurPreviewReusesOnlyMatchingSourceAndRadius() throws {
        let source = fixture()
        let id = UUID()
        func preview(_ sourceID: UUID, _ radius: CGFloat) throws -> CGImage {
            try XCTUnwrap(Annotation.blurredSourceImage(source: source, sourceID: sourceID, radius: radius))
        }
        let first = try preview(id, 6.1)
        XCTAssertTrue(try preview(id, 6.1) === first)
        XCTAssertFalse(try preview(id, 6.4) === first)
        XCTAssertFalse(try preview(UUID(), 6.1) === first)
    }

    func testRedactMosaicSamplesUnderlyingPixels() throws {
        let doc = MarkupDocument(source: fixture(80, 60), selection: CGRect(x: 0, y: 0, width: 80, height: 60))
        doc.append(Annotation(tool: .redact, points: [.init(x: 10, y: 10), .init(x: 50, y: 50)], ink: Ink.palette[0], width: 4))
        let rendered = try doc.rendered()
        // Outside redaction stays pure red top and pure blue bottom
        XCTAssertEqual(pixel(rendered, x: 2, y: 2), [255, 0, 0, 255])
        XCTAssertEqual(pixel(rendered, x: 2, y: 55), [0, 0, 255, 255])
        // Inside redaction spanning the red/blue seam averages or samples mosaic blocks
        let topInside = pixel(rendered, x: 20, y: 14)
        let bottomInside = pixel(rendered, x: 20, y: 46)
        XCTAssertGreaterThan(topInside[0], 120)
        XCTAssertGreaterThan(bottomInside[2], 120)
    }

    func testMoveClampsPixelsAndTranslatesRedoHistory() {
        let doc = MarkupDocument(source: fixture(), selection: CGRect(x: 10, y: 5, width: 25, height: 20))
        doc.append(.init(tool: .arrow, points: [.init(x: 12, y: 8), .init(x: 24, y: 19)], ink: Ink.palette[0], width: 2))
        doc.undo()
        doc.moveSelection(to: CGPoint(x: 1000, y: -2))
        doc.redo()
        XCTAssertEqual(doc.selection?.origin, .init(x: 55, y: 0))
        XCTAssertEqual(doc.annotations.first?.points.first, CGPoint(x: 57, y: 3))
        doc.undo()
        doc.append(.init(tool: .pen, points: [.zero], ink: Ink.palette[1], width: 3))
        XCTAssertTrue(doc.undone.isEmpty)
    }

    func testSelectionAndResizeHandleRespectBounds() throws {
        let doc = MarkupDocument(source: fixture(), selection: CGRect(x: -7, y: -4, width: 17, height: 12))
        XCTAssertEqual(try doc.rendered().width, 10)
        XCTAssertEqual(try doc.rendered().height, 8)
        XCTAssertEqual(Grip.left.resized(CGRect(x: 10, y: 10, width: 12, height: 8), to: CGPoint(x: 100, y: 11)).width, 1)
        doc.selection = .zero
        XCTAssertThrowsError(try doc.rendered())
    }

    @MainActor func testQuickSavesNeverOverwriteAndLibraryPersists() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = fixture(), date = Date()
        let first = try ImageFile.save(image, to: root, format: .png, date: date)
        let second = try ImageFile.save(image, to: root, format: .png, date: date)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(ImageFile.load(first)?.width, image.width)
        let jpg = try ImageFile.save(image, to: root, format: .jpeg, date: date)
        XCTAssertEqual(jpg.pathExtension, "jpg")
        XCTAssertEqual(ImageFile.load(jpg)?.height, image.height)
        let heic = try ImageFile.save(image, to: root, format: .heic, date: date)
        XCTAssertEqual(heic.pathExtension, "heic")
        XCTAssertEqual(ImageFile.load(heic)?.width, image.width)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
                       [first, second, jpg, heic].map(\.lastPathComponent).sorted())
        XCTAssertEqual(pixel(try XCTUnwrap(ImageFile.load(first)), x: 0, y: 0), pixel(image, x: 0, y: 0))
        let domain = "StillframeTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        let state = StudioState(defaults: prefs)
        state.record(first, image: image)
        state.record(first, image: image)
        XCTAssertEqual(StudioState(defaults: prefs).saved.count, 1)
        XCTAssertEqual(StudioState(defaults: prefs).saved.first?.width, image.width)
        state.forget(state.saved[0])
        XCTAssertTrue(StudioState(defaults: prefs).saved.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
    }

    @MainActor func testThumbnailCacheRespectsRequestedSizeAndSavedRevision() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let date = Date()
        try ImageFile.data(fixture(720, 360), as: .png).write(to: url)
        let first = SavedCapture(url: url, date: date, width: 720, height: 360)
        let cache = ThumbnailCache()
        let menuPreview = await cache.thumbnail(for: first, maxSize: 180)
        let libraryPreview = await cache.thumbnail(for: first, maxSize: 340)
        XCTAssertEqual(menuPreview?.width, 180)
        XCTAssertEqual(libraryPreview?.width, 340)
        XCTAssertEqual(libraryPreview?.height, 170)

        try ImageFile.data(fixture(360, 720), as: .png).write(to: url, options: .atomic)
        let second = SavedCapture(url: url, date: date.addingTimeInterval(1), width: 360, height: 720)
        let updated = await cache.thumbnail(for: second, maxSize: 340)
        XCTAssertEqual(updated?.width, 170)
        XCTAssertEqual(updated?.height, 340)
    }

    func testClipboardPublishesAnInteroperableImage() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try CaptureClipboard.write(fixture(), to: board)
        XCTAssertNotNil(board.data(forType: .png)); XCTAssertNotNil(board.data(forType: .tiff))
        XCTAssertTrue(board.canReadObject(forClasses: [NSImage.self], options: nil))
    }

    func testCustomShortcutsAndFunctionPreferencesPersistAndResolveConflicts() throws {
        var shortcuts = ShortcutConfig.default
        let customSave = KeyCombo.cmd("k", keyCode: kVK_ANSI_K)
        shortcuts.set(customSave, for: .save)
        XCTAssertEqual(shortcuts.combo(for: .save), customSave)
        // Rebinding another in-editor action to ⌘K clears .save's conflict
        shortcuts.set(customSave, for: .pin)
        XCTAssertNil(shortcuts.combo(for: .save))
        XCTAssertEqual(shortcuts.combo(for: .pin), customSave)

        var functions = FunctionConfig.default
        functions.toggleAction(.autoRedact)
        XCTAssertTrue(functions.enabledActions.contains(.autoRedact))
        functions.moveAction(.autoRedact, offset: -1)
        XCTAssertEqual(functions.enabledActions[functions.enabledActions.count - 2], .autoRedact)
        functions.toggleTool(.marker)
        XCTAssertFalse(functions.enabledTools.contains(.marker))

        let encoded = try JSONEncoder().encode(functions)
        let decoded = try JSONDecoder().decode(FunctionConfig.self, from: encoded)
        XCTAssertEqual(decoded, functions)

        // Obsolete clutter toolbar actions are curated out and OCR is clearly titled "OCR"
        XCTAssertEqual(ToolbarActionItem.ocr.title, "OCR")
        XCTAssertTrue(ToolbarActionItem.editableCases.contains(.ocr))
        XCTAssertFalse(ToolbarActionItem.editableCases.contains(.search))
        XCTAssertFalse(ToolbarActionItem.editableCases.contains(.webEdit))
        let legacyTrimmed = FunctionConfig.sanitizedActions([.undo, .search, .link, .ocr, .copy], primary: .copy)
        XCTAssertEqual(legacyTrimmed, [.undo, .ocr, .copy])
    }

    func testDownscaleTo1xRenderForExport() async throws {
        let doc = MarkupDocument(
            source: fixture(200, 120),
            selection: CGRect(x: 0, y: 0, width: 200, height: 120),
            logicalScale: 2
        )
        let full = try await doc.snapshot.renderForExport(downscaleTo1x: false)
        XCTAssertEqual(full.width, 200)
        XCTAssertEqual(full.height, 120)

        let downscaled = try await doc.snapshot.renderForExport(downscaleTo1x: true)
        XCTAssertEqual(downscaled.width, 100)
        XCTAssertEqual(downscaled.height, 60)
    }

    func testFunctionConfigBackwardCompatibleDecodingAndSettingsEnums() throws {
        let legacyJSON = Data(#"{"afterCapture":"save","delay":5,"menuBarOnly":false}"#.utf8)
        let decoded = try JSONDecoder().decode(FunctionConfig.self, from: legacyJSON)
        XCTAssertFalse(decoded.menuBarOnly)
        XCTAssertTrue(decoded.autoDetectSnip)
        XCTAssertEqual(decoded.menuBarClick, .menu)
        XCTAssertEqual(decoded.menuBarRightClick, .menu)
        XCTAssertEqual(decoded.exportQuality, .best)
        XCTAssertFalse(decoded.downscaleTo1x)
        XCTAssertFalse(ExportFormat.png.supportsQuality)
        XCTAssertTrue(ExportFormat.jpeg.supportsQuality)
        XCTAssertTrue(ExportFormat.heic.supportsQuality)
        XCTAssertTrue(MenuBarClickAction.allCases.contains(.studio))
        XCTAssertTrue(MenuBarRightClickAction.allCases.contains(.capture))
        XCTAssertTrue(decoded.menuBarShowCapture)
        XCTAssertFalse(decoded.menuBarShowOptions)
        XCTAssertTrue(decoded.menuBarShowRecent)
        XCTAssertEqual(decoded.menuBarRecentLimit, 3)
        XCTAssertTrue(decoded.menuBarShowSubtitle)
        XCTAssertTrue(decoded.menuBarShowHeaderActions)
        XCTAssertEqual(decoded.menuBarCaptureItems, [.capture, .scroll, .ocr])
        XCTAssertEqual(MenuBarCaptureItem.visibleCases, [.capture, .scroll, .ocr, .previous])
        XCTAssertEqual(MenuBarCaptureItem.allCases.count, 7)

        // Legacy .area/.window/.display values collapse cleanly to .capture.
        let legacyItemsJSON = Data("""
        {"menuBarCaptureItems":["area","window","display","scroll","ocr"]}
        """.utf8)
        let legacyDecoded = try JSONDecoder().decode(FunctionConfig.self, from: legacyItemsJSON)
        XCTAssertEqual(legacyDecoded.menuBarCaptureItems, [.capture, .scroll, .ocr])
    }

    @MainActor func testScopedAndFullResetsAndPrimaryActionVisibility() throws {
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = StudioState(defaults: defaults)
        XCTAssertEqual(state.page, .screenshot)
        state.mode = .window
        state.format = .jpeg
        state.folder = FileManager.default.temporaryDirectory
        state.functions.includeCursor = true
        state.functions.windowShadow = true
        state.functions.showCrosshair = false
        state.functions.showSelectionSize = false
        state.functions.downscaleTo1x = true
        state.functions.copyOnSave = true
        state.functions.menuBarShowCapture = false
        state.functions.menuBarShowOptions = true
        state.functions.menuBarShowRecent = false
        state.functions.menuBarRecentLimit = 6
        state.functions.menuBarShowSubtitle = false
        state.functions.menuBarShowHeaderActions = false
        state.functions.toggleMenuBarCaptureItem(.previous)
        XCTAssertTrue(state.functions.menuBarCaptureItems.contains(.previous))
        // Cannot toggle off the last remaining item
        for item in MenuBarCaptureItem.visibleCases where item != .capture {
            if state.functions.menuBarCaptureItems.contains(item) {
                state.functions.toggleMenuBarCaptureItem(item)
            }
        }
        XCTAssertEqual(state.functions.menuBarCaptureItems, [.capture])
        state.functions.toggleMenuBarCaptureItem(.capture)
        XCTAssertEqual(state.functions.menuBarCaptureItems, [.capture])
        state.functions.toggleAction(.save)
        XCTAssertFalse(state.functions.enabledActions.contains(.save))
        state.functions.setPrimaryAction(.save)
        XCTAssertEqual(state.functions.primaryAction, .save)
        XCTAssertTrue(state.functions.enabledActions.contains(.save))
        defaults.set(10.0, forKey: "strokeWidth")

        // Verify crosshair, show dimensions, and menu bar customizations persist across StudioState reloads
        let reloaded = StudioState(defaults: defaults)
        XCTAssertFalse(reloaded.functions.showCrosshair)
        XCTAssertFalse(reloaded.functions.showSelectionSize)
        XCTAssertFalse(reloaded.functions.menuBarShowCapture)
        XCTAssertTrue(reloaded.functions.menuBarShowOptions)
        XCTAssertEqual(reloaded.functions.menuBarRecentLimit, 6)
        XCTAssertEqual(reloaded.functions.menuBarCaptureItems, [.capture])

        state.resetMenuBar()
        XCTAssertTrue(state.functions.menuBarShowCapture)
        XCTAssertFalse(state.functions.menuBarShowOptions)
        XCTAssertTrue(state.functions.menuBarShowRecent)
        XCTAssertEqual(state.functions.menuBarRecentLimit, 3)
        XCTAssertTrue(state.functions.menuBarShowSubtitle)
        XCTAssertTrue(state.functions.menuBarShowHeaderActions)
        XCTAssertEqual(state.functions.menuBarCaptureItems, [.capture, .scroll, .ocr])

        state.resetCapture()
        XCTAssertEqual(state.mode, .area)
        XCTAssertFalse(state.functions.includeCursor)
        XCTAssertFalse(state.functions.windowShadow)
        XCTAssertTrue(state.functions.showCrosshair)
        XCTAssertTrue(state.functions.showSelectionSize)
        XCTAssertEqual(state.format, .jpeg)

        state.resetExport()
        XCTAssertEqual(state.format, .png)
        XCTAssertEqual(state.folder, StudioState.defaultFolder)
        XCTAssertFalse(state.functions.downscaleTo1x)
        XCTAssertFalse(state.functions.copyOnSave)

        state.resetEditor()
        XCTAssertEqual(state.functions.primaryAction, .copy)
        XCTAssertNil(defaults.object(forKey: "strokeWidth"))

        state.mode = .display
        state.format = .heic
        state.shortcuts.set(nil, for: .capture)
        state.resetAllPreferences()
        XCTAssertEqual(state.mode, .area)
        XCTAssertEqual(state.format, .png)
        XCTAssertNotNil(state.shortcuts.combo(for: .capture))

        XCTAssertTrue(ShortcutRecorder.isReservedSingleKey(KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [])))
        XCTAssertTrue(ShortcutRecorder.isReservedSingleKey(KeyCombo(keyCode: UInt16(kVK_Return), modifiers: [])))
        XCTAssertTrue(ShortcutRecorder.isReservedSingleKey(KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [])))
        XCTAssertFalse(ShortcutRecorder.isReservedSingleKey(KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command])))
        XCTAssertFalse(ShortcutRecorder.isReservedSingleKey(KeyCombo.single("a", keyCode: kVK_ANSI_A)))
    }

    @MainActor func testDeleteCaptureMovesToTrashAndForgetsFromLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = try ImageFile.save(fixture(), to: root, format: .png)
        let domain = "StillframeTests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }

        let state = StudioState(defaults: prefs)
        state.record(fileURL, image: fixture())
        let entry = try XCTUnwrap(state.saved.first)

        // Failed trash leaves both file and library entry intact
        enum MockError: Error { case denied }
        XCTAssertThrowsError(try state.delete(entry) { _ in throw MockError.denied })
        XCTAssertEqual(state.saved.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        // Successful trash removes file from disk (to Trash) and forgets from StudioState
        let trashDir = root.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let didTrash = try state.delete(entry) { url in
            try FileManager.default.moveItem(at: url, to: trashDir.appendingPathComponent(url.lastPathComponent))
        }
        XCTAssertTrue(didTrash)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertTrue(StudioState(defaults: prefs).saved.isEmpty)

        // Missing file still forgets cleanly
        let ghost = SavedCapture(url: root.appendingPathComponent("missing.png"), date: Date(), width: 10, height: 10)
        state.record(ghost.url, image: fixture())
        XCTAssertFalse(try state.delete(try XCTUnwrap(state.saved.first)))
        XCTAssertTrue(state.saved.isEmpty)
    }

    func testScrollStitcherStitchesOverlappingStripsAndDeduplicatesFrames() throws {
        let width = 160
        let height = 300
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let band = y / 14
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let cell = (x / 16 + band) % 4
                let r = UInt8((band * 23 + cell * 47) % 240)
                let g = UInt8((cell * 61 + y / 2) % 240)
                let b = UInt8(((x + y) * 3) % 240)
                bytes[idx] = r
                bytes[idx + 1] = g
                bytes[idx + 2] = b
                bytes[idx + 3] = 255
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let tallSource = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))

        let frame1 = try XCTUnwrap(tallSource.cropping(to: CGRect(x: 0, y: 0, width: width, height: 140)))
        let frame2 = try XCTUnwrap(tallSource.cropping(to: CGRect(x: 0, y: 70, width: width, height: 140)))
        let frame3 = try XCTUnwrap(tallSource.cropping(to: CGRect(x: 0, y: 140, width: width, height: 140)))

        let stitcher = ScrollStitcher()
        XCTAssertTrue(stitcher.append(frame1))
        XCTAssertFalse(stitcher.append(frame1), "Identical consecutive frame must be ignored")
        XCTAssertTrue(stitcher.append(frame2))
        XCTAssertTrue(stitcher.append(frame3))
        XCTAssertEqual(stitcher.frameCount, 3)

        let stitched = try XCTUnwrap(stitcher.finish())
        XCTAssertEqual(stitched.width, width)
        XCTAssertGreaterThan(stitched.height, 250)
        XCTAssertLessThanOrEqual(stitched.height, 290)
        XCTAssertEqual(pixel(stitched, x: 24, y: 10), pixel(frame1, x: 24, y: 10))
    }

    func testTextRecognitionDetectsRenderedTextAndSensitiveBoxes() async throws {
        let w = 640
        let h = 180
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: w, height: h)).fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 28, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        NSString("Contact: team@example.com").draw(at: NSPoint(x: 24, y: 96), withAttributes: attrs)
        NSString("Server: 192.168.10.25").draw(at: NSPoint(x: 24, y: 40), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        let cg = try XCTUnwrap(rep.cgImage)
        let result = try await TextRecognition.recognize(cg)
        XCTAssertTrue(result.preferredCopyString.localizedCaseInsensitiveContains("example.com"))
        let boxes = try await TextRecognition.sensitiveBoxes(in: cg)
        XCTAssertFalse(boxes.isEmpty)
        for box in boxes {
            XCTAssertTrue(CGRect(x: 0, y: 0, width: w, height: h).intersects(box))
        }
    }

    @MainActor func testURLSchemeRoutingValidation() throws {
        let tempImg = FileManager.default.temporaryDirectory.appendingPathComponent("stillframe-route-\(UUID().uuidString).png")
        try ImageFile.data(fixture(), as: .png).write(to: tempImg)
        defer { try? FileManager.default.removeItem(at: tempImg) }
        let app = AppController(state: StudioState(defaults: makeIsolatedDefaults()))
        XCTAssertFalse(app.handleIncomingURL(URL(string: "stillframe://nonexistent")!))
        XCTAssertFalse(app.handleIncomingURL(URL(string: "stillframe://open")!))
        XCTAssertFalse(app.handleIncomingURL(URL(string: "stillframe://open?path=/tmp/does-not-exist-\(UUID().uuidString).png")!))
        XCTAssertTrue(app.handleIncomingURL(URL(string: "stillframe://open?path=\(tempImg.path)")!))
    }

    @MainActor func testSilentStartupAndExplicitStudioAccess() throws {
        let application = NSApplication.shared
        let state = StudioState(defaults: makeIsolatedDefaults())
        state.functions.launchInBackground = false
        let app = AppController(state: state)
        XCTAssertFalse(app.applicationShouldOpenUntitledFile(application))
        XCTAssertFalse(app.applicationShouldHandleReopen(application, hasVisibleWindows: false))
        XCTAssertNil(app.studioWindow)
        XCTAssertTrue(app.handleIncomingURL(try XCTUnwrap(URL(string: "stillframe://studio"))))
        let window = try XCTUnwrap(app.studioWindow)
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(window.isRestorable)
        window.close()
    }

    func testSampleImageCacheKeysByMaxSize() throws {
        let small = try XCTUnwrap(ImageFile.cachedSampleImage(maxSize: 96))
        let large = try XCTUnwrap(ImageFile.cachedSampleImage(maxSize: 1600))
        XCTAssertLessThanOrEqual(max(small.width, small.height), 96)
        XCTAssertGreaterThan(max(large.width, large.height), 900)
    }

    func testLossyPreferencesDecodingAndPrimaryActionCleanup() throws {
        // ShortcutConfig skips unknown action keys instead of discarding valid ones
        let rawShortcuts = Data("[\"unknownAction\", null, \"capture\", {\"keyCode\": 25, \"modifiers\": 768, \"key\": \"9\"}]".utf8)
        let decodedShortcuts = try JSONDecoder().decode(ShortcutConfig.self, from: rawShortcuts)
        XCTAssertEqual(decodedShortcuts.combo(for: .capture)?.key, "9")

        // FunctionConfig skips unknown enum cases and clamps out-of-range numbers
        let rawConfig = Data("""
        {"enabledTools":["unknown","arrow"],"enabledActions":["unknown","copy"],"primaryAction":"copy","historyLimit":999,"menuBarRecentLimit":0,"spotlightStrength":99,"blurStrength":-5,"menuBarCaptureItems":["bogus","ocr"]}
        """.utf8)
        let decoded = try JSONDecoder().decode(FunctionConfig.self, from: rawConfig)
        XCTAssertTrue(decoded.enabledTools.contains(.select))
        XCTAssertTrue(decoded.enabledTools.contains(.arrow))
        XCTAssertEqual(decoded.historyLimit, 200)
        XCTAssertEqual(decoded.menuBarRecentLimit, 1)
        XCTAssertEqual(decoded.spotlightStrength, 24)
        XCTAssertEqual(decoded.blurStrength, 1)
        XCTAssertEqual(decoded.menuBarCaptureItems, [.ocr])

        // Switching primary action away from .copyAndSave removes it cleanly
        var cfg = FunctionConfig.default
        cfg.setPrimaryAction(.copyAndSave)
        XCTAssertTrue(cfg.enabledActions.contains(.copyAndSave))
        cfg.setPrimaryAction(.copy)
        XCTAssertFalse(cfg.enabledActions.contains(.copyAndSave))
        XCTAssertTrue(cfg.enabledActions.contains(.copy))
    }
}
