import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import Stillframe

final class EditorCanvasTests: XCTestCase {
    @MainActor func testDocumentRevisionAndOverlayMarksCache() throws {
        _ = NSApplication.shared
        let doc = MarkupDocument(source: fixture(200, 120), selection: CGRect(x: 20, y: 20, width: 120, height: 80))
        XCTAssertEqual(doc.revision, 0)
        let white = Ink.palette.first { $0.name == "White" }!
        doc.append(Annotation(tool: .line, points: [CGPoint(x: 30, y: 40), CGPoint(x: 110, y: 40)], ink: white, width: 6))
        XCTAssertEqual(doc.revision, 1)
        doc.undo()
        XCTAssertEqual(doc.revision, 2)
        doc.redo()
        XCTAssertEqual(doc.revision, 3)
        doc.moveSelection(to: CGPoint(x: 25, y: 20))
        XCTAssertEqual(doc.revision, 4)

        let canvas = EditorCanvas(document: doc, presentation: .display, defaults: makeIsolatedDefaults())
        let window = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 200, height: 120),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close() }
        canvas.layoutSubtreeIfNeeded()

        let overlay = try XCTUnwrap(canvas.subviews.first { $0 is OverlayView })
        let w = Int(overlay.bounds.width), h = Int(overlay.bounds.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        overlay.draw(overlay.bounds)
        overlay.draw(overlay.bounds)
        NSGraphicsContext.restoreGraphicsState()

        let cg = try XCTUnwrap(ctx.makeImage())
        XCTAssertEqual(pixel(cg, x: 70, y: 40), [255, 255, 255, 255])
        XCTAssertEqual(pixel(cg, x: 70, y: 80), [0, 0, 0, 0])
    }


    @MainActor func testNewMarkupToolsBackdropAndAnnotationEditingUndoRedo() throws {
        let source = fixture(200, 120)
        let doc = MarkupDocument(source: source, selection: CGRect(x: 0, y: 0, width: 200, height: 120))
        doc.backdrop = CanvasBackdrop(enabled: true, preset: .aurora, padding: 30, cornerRadius: 12, shadow: 0.4, aspect: .ratio16x9)
        let framed = try XCTUnwrap(doc.snapshot.rendered())
        XCTAssertGreaterThan(framed.width, 200)
        XCTAssertGreaterThan(framed.height, 120)
        let framedRatio = CGFloat(framed.width) / CGFloat(framed.height)
        XCTAssertEqual(framedRatio, 16.0 / 9.0, accuracy: 0.03)

        XCTAssertEqual(doc.nextCounterNumber(), 1)
        let counter1 = Annotation(tool: .counter, points: [CGPoint(x: 40, y: 40)], ink: Ink.palette[1], width: 4, counterNumber: doc.nextCounterNumber())
        doc.append(counter1)
        XCTAssertEqual(doc.nextCounterNumber(), 2)

        var arrow = Annotation(
            tool: .arrow,
            points: [CGPoint(x: 20, y: 80), CGPoint(x: 160, y: 80)],
            ink: Ink.palette[0],
            width: 3
        )
        XCTAssertTrue(arrow.hitTest(CGPoint(x: 90, y: 80)))
        XCTAssertEqual(arrow.handles().count, 3)
        arrow.dragHandle(.controlPoint, to: CGPoint(x: 90, y: 20))
        let midHandle = arrow.handles().first {
            if case .controlPoint = $0.handle { return true }
            return false
        }?.point
        XCTAssertEqual(midHandle?.x ?? 0, 90, accuracy: 0.1)
        XCTAssertEqual(midHandle?.y ?? 0, 20, accuracy: 0.1)
        XCTAssertTrue(arrow.hitTest(CGPoint(x: 90, y: 20)))

        doc.append(arrow)
        var movedArrow = arrow
        movedArrow.offsetBy(dx: 10, dy: -5)
        doc.replaceAnnotation(id: arrow.id, with: movedArrow)
        XCTAssertEqual(doc.annotation(for: arrow.id)?.points.first, CGPoint(x: 30, y: 75))
        XCTAssertTrue(doc.deleteAnnotation(id: counter1.id))
        XCTAssertEqual(doc.annotations.count, 1)

        doc.undo()
        XCTAssertEqual(doc.annotations.count, 2)
        doc.undo()
        XCTAssertEqual(doc.annotation(for: arrow.id)?.points.first, CGPoint(x: 20, y: 80))
        doc.redo()
        XCTAssertEqual(doc.annotation(for: arrow.id)?.points.first, CGPoint(x: 30, y: 75))

        doc.backdrop = CanvasBackdrop()
        let callout = Annotation(
            tool: .callout,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 140, y: 60)],
            ink: Ink.palette[2],
            width: 3,
            text: "Note",
            controlPoint: CGPoint(x: 45, y: 82)
        )
        let spotlight = Annotation(tool: .spotlight, points: [CGPoint(x: 70, y: 30), CGPoint(x: 130, y: 90)], ink: Ink.palette[0], width: 2)
        let blur = Annotation(tool: .blur, points: [CGPoint(x: 10, y: 70), CGPoint(x: 60, y: 110)], ink: Ink.palette[0], width: 2)
        doc.append(callout)
        doc.append(spotlight)
        doc.append(blur)
        let rendered = try XCTUnwrap(doc.snapshot.rendered())
        XCTAssertEqual(rendered.width, 200)
        XCTAssertEqual(rendered.height, 120)
        // Spotlight dims outside pixels while leaving spotlight interior bright
        let outsideSpot = pixel(rendered, x: 5, y: 5)
        XCTAssertLessThan(outsideSpot[0], 180)
    }

    @MainActor func testImageStitcherCropAspectRatioAndNewSettings() throws {
        let a = fixture(100, 60)
        let b = fixture(80, 40)
        let vertical = try XCTUnwrap(ImageStitcher.combine([a, b], direction: .vertical, spacing: 10))
        XCTAssertEqual(vertical.width, 100)
        XCTAssertEqual(vertical.height, 110)

        let horizontal = try XCTUnwrap(ImageFile.stitch([a, b], axis: .horizontal, spacing: 8))
        XCTAssertEqual(horizontal.width, 188)
        XCTAssertEqual(horizontal.height, 60)

        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let doc = MarkupDocument(source: fixture(800, 600), selection: CGRect(x: 0, y: 0, width: 800, height: 600))
        let canvas = EditorCanvas(document: doc, presentation: .display, functions: .default, shortcuts: .default, defaults: defaults)
        canvas.applyCropAspectRatio(.wide16x9)
        let sel = try XCTUnwrap(doc.selection)
        XCTAssertEqual(sel.width / max(1, sel.height), 16.0 / 9.0, accuracy: 0.02)

        let state = StudioState(defaults: defaults)
        state.functions.hideDesktopIcons = true
        state.functions.cleanWallpaper = true
        state.functions.quickAccessOverlay = false
        state.functions.quickAccessCorner = .bottomLeft
        state.functions.captureDelay = .five
        state.functions.showMagnifier = false
        state.functions.linkExpiration = .threeDays
        state.functions.customUploadURL = "https://uploads.example.com/api"
        state.rememberArea(CGRect(x: 12, y: 24, width: 320, height: 180), displayID: 1)

        let reloaded = StudioState(defaults: defaults)
        XCTAssertTrue(reloaded.functions.hideDesktopIcons)
        XCTAssertTrue(reloaded.functions.cleanWallpaper)
        XCTAssertFalse(reloaded.functions.quickAccessOverlay)
        XCTAssertEqual(reloaded.functions.quickAccessCorner, .bottomLeft)
        XCTAssertEqual(reloaded.functions.captureDelay, .five)
        XCTAssertFalse(reloaded.functions.showMagnifier)
        XCTAssertEqual(reloaded.functions.linkExpiration, .threeDays)
        XCTAssertEqual(reloaded.functions.customUploadURL, "https://uploads.example.com/api")
        XCTAssertEqual(reloaded.lastCaptureArea?.rect, CGRect(x: 12, y: 24, width: 320, height: 180))
    }

    @MainActor func testSemanticSymbolMotionMappingAndAppKitButtonSafety() throws {
        XCTAssertEqual(SymbolMotion.classify("gearshape"), .turnClockwise)
        XCTAssertEqual(SymbolMotion.classify("timer"), .turnClockwise)
        XCTAssertEqual(SymbolMotion.classify("dial.medium"), .dialKnob)
        XCTAssertEqual(SymbolMotion.classify("arrow.counterclockwise"), .turnCounterClockwise)
        XCTAssertEqual(SymbolMotion.classify("arrow.uturn.forward"), .turnClockwise)
        XCTAssertEqual(SymbolMotion.classify("arrow.up.and.down.text.horizontal"), .scrollVertical)
        XCTAssertEqual(SymbolMotion.classify("arrow.up.right"), .launchTopRight)
        XCTAssertEqual(SymbolMotion.classify("arrow.down.to.line"), .pressDown)
        XCTAssertEqual(SymbolMotion.classify("square.and.arrow.up"), .liftUp)
        XCTAssertEqual(SymbolMotion.classify("pin"), .pressDown)
        XCTAssertEqual(SymbolMotion.classify("pencil.tip"), .sketchStroke)
        XCTAssertEqual(SymbolMotion.classify("viewfinder"), .shutterPulse)
        XCTAssertEqual(SymbolMotion.classify("text.viewfinder"), .shutterPulse)
        XCTAssertEqual(SymbolMotion.classify("sparkle.magnifyingglass"), .shutterPulse)
        XCTAssertEqual(SymbolMotion.classify("speaker.wave.2"), .rippleWave)
        XCTAssertEqual(SymbolMotion.classify("light.beacon.max"), .rippleWave)
        XCTAssertEqual(SymbolMotion.classify("arrow.down.right.and.arrow.up.left"), .compressInward)
        XCTAssertEqual(SymbolMotion.classify("rectangle.split.1x2"), .splitVertical)
        XCTAssertEqual(SymbolMotion.classify("rectangle.split.2x1"), .splitHorizontal)
        XCTAssertEqual(SymbolMotion.classify("trash"), .trashShake)
        XCTAssertEqual(SymbolMotion.classify("plus"), .quarterTurn)
        XCTAssertEqual(SymbolMotion.classify("circle.lefthalf.filled"), .flipHalf)
        XCTAssertEqual(SymbolMotion.classify("eye.slash"), .shutterPulse)

        let window = NSWindow(
            contentRect: CGRect(x: -1200, y: 100, width: 140, height: 60),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }

        var clicks = 0
        let toolBtn = ToolButton("Settings", symbol: "gearshape") { clicks += 1 }
        toolBtn.frame = CGRect(x: 8, y: 12, width: 32, height: 32)
        let grip = DragGripButton("Drag", symbol: "arrow.up.forward.square") { nil }
        grip.frame = CGRect(x: 48, y: 12, width: 32, height: 32)

        window.contentView?.addSubview(toolBtn)
        window.contentView?.addSubview(grip)
        window.orderBack(nil)
        window.displayIfNeeded()

        let enterEvent = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseEntered,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            trackingNumber: 1,
            userData: nil
        ))
        let exitEvent = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseExited,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            trackingNumber: 1,
            userData: nil
        ))
        toolBtn.mouseEntered(with: enterEvent)
        toolBtn.performClick(nil)
        toolBtn.mouseExited(with: exitEvent)
        grip.mouseEntered(with: enterEvent)
        grip.mouseExited(with: exitEvent)
        toolBtn.active = true
        XCTAssertEqual(clicks, 1)
        XCTAssertTrue(toolBtn.active)
    }

    @MainActor func testMagnifierHexAndAlpineOrientationAndCalloutTopTail() throws {
        // fixture(80, 60): top half (y < 30) is pure red #FF0000, bottom half is pure blue #0000FF
        let src = fixture(80, 60)
        let loupe = MagnifierLoupeView(source: src)
        loupe.update(sourcePoint: CGPoint(x: 10, y: 5), viewPoint: CGPoint(x: 40, y: 20), in: CGRect(x: 0, y: 0, width: 300, height: 300))
        XCTAssertEqual(loupe.currentHex, "#FF0000")
        loupe.update(sourcePoint: CGPoint(x: 10, y: 50), viewPoint: CGPoint(x: 40, y: 120), in: CGRect(x: 0, y: 0, width: 300, height: 300))
        XCTAssertEqual(loupe.currentHex, "#0000FF")

        // Alpine backdrop must render upright (matching top-left pixel ordering of AlpineLight.jpg, not inverted)
        let alpineDoc = MarkupDocument(source: src, selection: CGRect(x: 0, y: 0, width: 80, height: 60))
        alpineDoc.backdrop = CanvasBackdrop(enabled: true, preset: .alpine, padding: 24, cornerRadius: 8, shadow: 0, aspect: .auto)
        let framedAlpine = try XCTUnwrap(alpineDoc.snapshot.rendered())
        let sample = try XCTUnwrap(ImageFile.cachedSampleImage(maxSize: 1600))
        let topSample = pixel(sample, x: sample.width / 2, y: 4)
        let bottomSample = pixel(sample, x: sample.width / 2, y: sample.height - 5)
        let topFramed = pixel(framedAlpine, x: framedAlpine.width / 2, y: 2)
        // Top strip of framed backdrop should match top sky/mountain area much closer than bottom of AlpineLight
        let distToTop = abs(Int(topFramed[0]) - Int(topSample[0])) + abs(Int(topFramed[1]) - Int(topSample[1])) + abs(Int(topFramed[2]) - Int(topSample[2]))
        let distToBottom = abs(Int(topFramed[0]) - Int(bottomSample[0])) + abs(Int(topFramed[1]) - Int(bottomSample[1])) + abs(Int(topFramed[2]) - Int(bottomSample[2]))
        XCTAssertLessThan(distToTop, distToBottom)

        // Callout with tail dragged above bubble renders cleanly into the top region without throwing or clipping tail
        let calloutDoc = MarkupDocument(source: fixture(200, 140), selection: CGRect(x: 0, y: 0, width: 200, height: 140))
        calloutDoc.append(Annotation(
            tool: .callout,
            points: [CGPoint(x: 40, y: 60), CGPoint(x: 160, y: 110)],
            ink: Ink.palette[0],
            width: 3,
            text: "Top tail",
            controlPoint: CGPoint(x: 90, y: 20),
            filledStyle: true
        ))
        let calloutImg = try XCTUnwrap(calloutDoc.snapshot.rendered())
        let tailTipPixel = pixel(calloutImg, x: 90, y: 24)
        // Above callout box (red background), the upward tail paints Sky ink (blue > red)
        XCTAssertGreaterThan(tailTipPixel[2], tailTipPixel[0])

        // Undo coalescing keeps slider / scroll drags to one clean undo step
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let editDoc = MarkupDocument(source: fixture(300, 200), selection: CGRect(x: 0, y: 0, width: 300, height: 200))
        let rectMark = Annotation(tool: .rectangle, points: [CGPoint(x: 20, y: 20), CGPoint(x: 220, y: 160)], ink: Ink.palette[0], width: 2)
        let innerArrow = Annotation(tool: .arrow, points: [CGPoint(x: 80, y: 80), CGPoint(x: 160, y: 80)], ink: Ink.palette[1], width: 3)
        editDoc.append(innerArrow)
        editDoc.append(rectMark)
        XCTAssertFalse(rectMark.hitTestStroke(CGPoint(x: 120, y: 80), tolerance: 8))
        XCTAssertTrue(innerArrow.hitTestStroke(CGPoint(x: 120, y: 80), tolerance: 8))

        let canvas = EditorCanvas(document: editDoc, presentation: .display, functions: .default, shortcuts: .default, defaults: defaults)
        canvas.frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        canvas.layoutSubtreeIfNeeded()
        editDoc.selectedAnnotationID = innerArrow.id
        canvas.setWidth(6, coalesce: true)
        canvas.setWidth(10, coalesce: true)
        canvas.setWidth(14, coalesce: true)
        XCTAssertEqual(editDoc.annotation(for: innerArrow.id)?.width, 14)
        editDoc.undo()
        XCTAssertEqual(editDoc.annotation(for: innerArrow.id)?.width, 3)

        // BackdropControlsView fits inside its popover width cleanly
        let host = NSHostingController(rootView: BackdropControlsView(backdrop: CanvasBackdrop()) { _ in })
        XCTAssertLessThanOrEqual(host.view.fittingSize.width, 290)
    }

    @MainActor func testToolbarAlwaysSingleLineAndFitsShortCanvas() throws {
        _ = NSApplication.shared
        let doc = MarkupDocument(source: fixture(800, 600), selection: CGRect(x: 40, y: 40, width: 400, height: 300))
        let canvas = EditorCanvas(document: doc, presentation: .display, functions: .default, defaults: makeIsolatedDefaults())
        let marks = canvas.tools.marks
        XCTAssertEqual(marks.columns, 1)

        // All tool buttons must lie along a single vertical line (identical minX), never two columns
        var buttons: [ToolButton] = []
        var stack: [NSView] = [marks]
        while let view = stack.popLast() {
            if let btn = view as? ToolButton { buttons.append(btn) }
            stack.append(contentsOf: view.subviews)
        }
        XCTAssertEqual(buttons.count, MarkTool.allCases.count + 2)
        let xs = Set(buttons.map { Int($0.frame.minX.rounded()) })
        XCTAssertEqual(xs.count, 1)

        // When fitted into a shorter canvas, marks stays in 1 line and compresses within maxHeight
        marks.fit(maxHeight: 380)
        XCTAssertLessThanOrEqual(marks.frame.height, 380)
        XCTAssertEqual(Set(buttons.map { Int($0.frame.minX.rounded()) }).count, 1)
    }

    @MainActor func testCalloutWordWrapsAndExpandsForLongText() throws {
        _ = NSApplication.shared
        // 1. Word wrapping renders wrapped lines inside callout (without explicit \n)
        let white = Ink.palette.first { $0.name == "White" }!
        let doc = MarkupDocument(source: fixture(240, 180), selection: CGRect(x: 0, y: 0, width: 240, height: 180))
        doc.append(Annotation(
            tool: .callout,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 160, y: 120)],
            ink: white,
            width: 3,
            text: "First second third fourth fifth sixth seventh eighth",
            controlPoint: CGPoint(x: 50, y: 145),
            filledStyle: true
        ))
        let rendered = try XCTUnwrap(doc.snapshot.rendered())
        // Scan inside the bubble (x: 28..150, y: 28..112) for dark text pixels across multiple Y rows
        var rowsWithInk = Set<Int>()
        for y in 28..<112 {
            for x in 28..<150 {
                let p = pixel(rendered, x: x, y: y)
                if p[0] < 100 && p[1] < 100 && p[2] < 100 {
                    rowsWithInk.insert(y)
                    break
                }
            }
        }
        let span = (rowsWithInk.max() ?? 0) - (rowsWithInk.min() ?? 0)
        XCTAssertGreaterThan(span, 24, "Wrapped callout text must span multiple lines vertically, not clip to 1 line")

        // 2. Inline editing with distant top tail stays anchored to bubble (not tail) and grows bubble for long text
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let editDoc = MarkupDocument(source: fixture(400, 320), selection: CGRect(x: 0, y: 0, width: 400, height: 320))
        let canvas = EditorCanvas(document: editDoc, presentation: .display, defaults: defaults)
        let window = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 400, height: 320),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer { window.close() }
        canvas.layoutSubtreeIfNeeded()

        let existing = Annotation(
            tool: .callout,
            points: [CGPoint(x: 80, y: 140), CGPoint(x: 220, y: 184)],
            ink: white,
            width: 3,
            text: "Short",
            controlPoint: CGPoint(x: 110, y: 30),
            filledStyle: true
        )
        editDoc.append(existing)
        canvas.setTool(.select)
        let dbl = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: canvas.convert(CGPoint(x: 150, y: 162), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 2, pressure: 1
        ))
        canvas.mouseDown(with: dbl)
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertGreaterThanOrEqual(field.frame.minY, 140, "Inline editor must sit inside bubble, not jump up to tail tip")

        let longSentence = "This is a much longer callout note that definitely wraps onto multiple lines inside the bubble"
        field.stringValue = longSentence
        field.currentEditor()?.string = longSentence
        canvas.finishText()
        let updated = try XCTUnwrap(editDoc.annotation(for: existing.id))
        XCTAssertEqual(updated.text, longSentence)
        XCTAssertGreaterThan(updated.calloutBubbleBox.height, 44, "Bubble must expand vertically to keep all wrapped text visible")
    }

    @MainActor func testBlurAndSpotlightImprovementsAndOverlappingSpotlights() throws {
        _ = NSApplication.shared
        // 1. Blur mixes red/blue seam smoothly, preserves oval corners, and supports frosted glass
        let seam = fixture(120, 120)
        let blurDoc = MarkupDocument(source: seam, selection: CGRect(x: 0, y: 0, width: 120, height: 120))
        blurDoc.append(Annotation(
            tool: .blur,
            points: [CGPoint(x: 20, y: 30), CGPoint(x: 100, y: 90)],
            ink: Ink.palette[0],
            width: 6,
            shape: .ellipse,
            frostedStyle: true
        ))
        let blurred = try XCTUnwrap(blurDoc.snapshot.rendered())
        let centerBlur = pixel(blurred, x: 60, y: 60)
        XCTAssertGreaterThan(centerBlur[0], 40)
        XCTAssertGreaterThan(centerBlur[2], 40)
        // Corner of bounding rect outside oval remains pure red
        XCTAssertEqual(pixel(blurred, x: 21, y: 31), [255, 0, 0, 255])

        // 2. Overlapping spotlights merge cleanly without XOR dark intersection, and strength scales dim intensity
        let spotDoc = MarkupDocument(source: seam, selection: CGRect(x: 0, y: 0, width: 120, height: 120))
        spotDoc.append(Annotation(tool: .spotlight, points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 80)], ink: Ink.palette[0], width: 4, strength: 2))
        spotDoc.append(Annotation(tool: .spotlight, points: [CGPoint(x: 50, y: 30), CGPoint(x: 105, y: 90)], ink: Ink.palette[0], width: 4, strength: 2))
        let spotLight = try XCTUnwrap(spotDoc.snapshot.rendered())
        // Overlap region (x: 65, y: 40 in top red half) must stay bright red, never XOR-dimmed
        let overlapPixel = pixel(spotLight, x: 65, y: 40)
        XCTAssertGreaterThan(overlapPixel[0], 235)

        let darkDoc = MarkupDocument(source: seam, selection: CGRect(x: 0, y: 0, width: 120, height: 120))
        darkDoc.append(Annotation(tool: .spotlight, points: [CGPoint(x: 30, y: 30), CGPoint(x: 90, y: 90)], ink: Ink.palette[0], width: 14, shape: .ellipse, strength: 20))
        let spotDark = try XCTUnwrap(darkDoc.snapshot.rendered())
        let outsideLight = pixel(spotLight, x: 5, y: 5)
        let outsideDark = pixel(spotDark, x: 5, y: 5)
        XCTAssertLessThan(outsideDark[0], outsideLight[0], "Higher spotlight strength must darken outside area more")
        // Corner of oval spotlight bounding box is outside the oval and therefore dimmed
        XCTAssertLessThan(pixel(spotDark, x: 31, y: 31)[0], 120)

        // 3. Tool menus expose Blur & Spotlight shape and style options
        let canvas = EditorCanvas(document: darkDoc, presentation: .display, defaults: makeIsolatedDefaults())
        let blurMenu = canvas.tools.sizeMenu(for: .blur)
        XCTAssertTrue(blurMenu.items.contains { $0.title == "Oval" })
        XCTAssertTrue(blurMenu.items.contains { $0.title == "Frosted Glass" })
        let spotMenu = canvas.tools.sizeMenu(for: .spotlight)
        XCTAssertTrue(spotMenu.items.contains { $0.title == "Oval" })
        XCTAssertTrue(spotMenu.items.contains { $0.title == "Soft Background Blur" })
    }

    @MainActor func testBackdropFitAndOCRSameRowAndSecrets() async throws {
        _ = NSApplication.shared
        // Fitted EditorCanvas zooms out when 9:16 tall backdrop is enabled so frame stays inside window bounds
        let doc = MarkupDocument(source: fixture(800, 300), selection: CGRect(x: 0, y: 0, width: 800, height: 300))
        let canvas = EditorCanvas(document: doc, presentation: .fitted, defaults: makeIsolatedDefaults())
        canvas.frame = CGRect(x: 0, y: 0, width: 700, height: 500)
        canvas.layoutSubtreeIfNeeded()
        let beforeScale = canvas.imageScaleX
        canvas.setBackdrop(CanvasBackdrop(enabled: true, preset: .aurora, padding: 80, cornerRadius: 16, shadow: 0.6, aspect: .ratio9x16))
        XCTAssertLessThan(canvas.imageScaleX, beforeScale)
        XCTAssertTrue(canvas.bounds.contains(canvas.imageRect))

        // OCR keeps horizontal same-row labels on one line and detects expanded secret patterns
        let w = 720, h = 180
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
            .font: NSFont.monospacedSystemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        NSString("Status:").draw(at: NSPoint(x: 24, y: 112), withAttributes: attrs)
        NSString("Active").draw(at: NSPoint(x: 220, y: 112), withAttributes: attrs)
        NSString("Authorization: Bearer abcdef1234567890xyz").draw(at: NSPoint(x: 24, y: 48), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        let cg = try XCTUnwrap(rep.cgImage)
        let ocr = try await TextRecognition.recognize(cg)
        let firstLine = ocr.text.components(separatedBy: "\n").first ?? ""
        XCTAssertTrue(firstLine.contains("Status") && firstLine.contains("Active"), "Same-row segments should stay on one line: \(ocr.text)")
        let boxes = try await TextRecognition.sensitiveBoxes(in: cg)
        XCTAssertFalse(boxes.isEmpty, "Should detect Bearer token")
    }

    @MainActor func testSpotlightAndBlurSettingsPersistApplyToCanvasAndReset() throws {
        _ = NSApplication.shared
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let state = StudioState(defaults: defaults)
        state.functions.spotlightShape = .ellipse
        state.functions.spotlightStrength = 14
        state.functions.spotlightSoftBackdrop = false
        state.functions.spotlightTintedBorder = true
        state.functions.blurShape = .ellipse
        state.functions.blurStrength = 10
        state.functions.blurFrosted = true

        let reloaded = StudioState(defaults: defaults)
        XCTAssertEqual(reloaded.functions.spotlightShape, .ellipse)
        XCTAssertEqual(reloaded.functions.spotlightStrength, 14)
        XCTAssertFalse(reloaded.functions.spotlightSoftBackdrop)
        XCTAssertTrue(reloaded.functions.spotlightTintedBorder)
        XCTAssertEqual(reloaded.functions.blurShape, .ellipse)
        XCTAssertEqual(reloaded.functions.blurStrength, 10)
        XCTAssertTrue(reloaded.functions.blurFrosted)

        let doc = MarkupDocument(source: fixture(200, 120), selection: CGRect(x: 0, y: 0, width: 200, height: 120))
        let canvas = EditorCanvas(document: doc, presentation: .display, functions: reloaded.functions, defaults: defaults)
        XCTAssertEqual(canvas.spotlightShape, .ellipse)
        XCTAssertEqual(canvas.spotlightStrength, 14)
        XCTAssertFalse(canvas.spotlightSoftBackdrop)
        XCTAssertTrue(canvas.spotlightTintActive)
        XCTAssertEqual(canvas.blurShape, .ellipse)
        XCTAssertEqual(canvas.blurStrength, 10)
        XCTAssertTrue(canvas.blurFrosted)
        XCTAssertEqual(canvas.effectiveStrength(for: .spotlight), 14)
        XCTAssertEqual(canvas.effectiveStrength(for: .blur), 10)

        let prefsHost = NSHostingController(rootView: EditorPreferencesView(state: state))
        XCTAssertGreaterThan(prefsHost.view.fittingSize.height, 200)

        reloaded.resetEditor()
        XCTAssertEqual(reloaded.functions.spotlightShape, .roundedRect)
        XCTAssertEqual(reloaded.functions.spotlightStrength, 4)
        XCTAssertTrue(reloaded.functions.spotlightSoftBackdrop)
        XCTAssertFalse(reloaded.functions.spotlightTintedBorder)
        XCTAssertEqual(reloaded.functions.blurShape, .roundedRect)
        XCTAssertEqual(reloaded.functions.blurStrength, 4)
        XCTAssertFalse(reloaded.functions.blurFrosted)
    }

    @MainActor func testToolbarStripeFixesCalloutResizeAndWrappedTools() throws {
        _ = NSApplication.shared
        let source = fixture(400, 260)
        let crop = CGRect(x: 0, y: 0, width: 400, height: 260)
        let doc = MarkupDocument(source: source, selection: crop)
        let canvas = EditorCanvas(document: doc, presentation: .display, defaults: makeIsolatedDefaults())
        let toolbar = canvas.tools
        let host = NSView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
        host.addSubview(toolbar.marks)
        host.addSubview(toolbar.actions)

        // Drag grip must never render default "Button" text over its icon.
        func findDragGrip(in view: NSView) -> DragGripButton? {
            if let g = view as? DragGripButton { return g }
            for child in view.subviews {
                if let found = findDragGrip(in: child) { return found }
            }
            return nil
        }
        let grip = try XCTUnwrap(findDragGrip(in: toolbar.actions))
        XCTAssertEqual(grip.title, "")
        XCTAssertEqual(grip.imagePosition, .imageOnly)

        // Clicking capsule margins/gaps on ToolStrip must hit the strip (never pass through to canvas).
        let marginPoint = CGPoint(x: toolbar.marks.bounds.midX, y: 1.5)
        let inSuper = toolbar.marks.convert(marginPoint, to: host)
        let hitView = try XCTUnwrap(host.hitTest(inSuper))
        XCTAssertTrue(hitView.isDescendant(of: toolbar.marks))
        XCTAssertFalse(hitView is ToolButton)
        let glassView = try XCTUnwrap(toolbar.marks.subviews.compactMap { $0 as? NSGlassEffectView }.first)
        XCTAssertEqual(glassView.cornerRadius, min(18, toolbar.marks.bounds.width / 2), accuracy: 0.5)
        XCTAssertNil(toolbar.marks.layer?.backgroundColor)
        XCTAssertEqual(glassView.style, .regular)
        XCTAssertNil(glassView.tintColor)

        // Legacy preference strings migrate cleanly to `.glass`, and pure Liquid Glass keeps zero tint override across Light/Dark.
        XCTAssertEqual(GlassPreference.resolve("automatic"), .glass)
        XCTAssertEqual(GlassPreference.resolve("clear"), .glass)
        XCTAssertEqual(GlassPreference.resolve("frosted"), .glass)
        XCTAssertEqual(GlassPreference.resolve("solid"), .solid)

        let lightWin = EditorWindow(contentRect: CGRect(x: -1200, y: 100, width: 520, height: 560),
                                    styleMask: .borderless, backing: .buffered, defer: false)
        lightWin.isReleasedWhenClosed = false
        defer { lightWin.close() }
        lightWin.appearance = NSAppearance(named: .aqua)
        let lightCanvas = EditorCanvas(document: MarkupDocument(source: source, selection: crop), presentation: .display, defaults: makeIsolatedDefaults())
        lightWin.contentView = lightCanvas
        lightCanvas.layoutSubtreeIfNeeded()
        let lightGlass = try XCTUnwrap(lightCanvas.tools.marks.subviews.compactMap { $0 as? NSGlassEffectView }.first)
        XCTAssertEqual(lightGlass.style, .regular)
        XCTAssertNil(lightGlass.tintColor)
        XCTAssertFalse(lightGlass.isHidden)
        let lightBannerGlass = try XCTUnwrap(lightCanvas.tools.sizePill.subviews.compactMap { $0 as? NSGlassEffectView }.first)
        XCTAssertEqual(lightBannerGlass.style, .regular)
        XCTAssertNil(lightBannerGlass.tintColor)

        // Solid mode hides the glass view and uses exact brand colours (citron in Light, olive in Dark).
        let previousStyle = UserDefaults.standard.object(forKey: GlassKeys.style)
        defer {
            if let previousStyle {
                UserDefaults.standard.set(previousStyle, forKey: GlassKeys.style)
            } else {
                UserDefaults.standard.removeObject(forKey: GlassKeys.style)
            }
            NotificationCenter.default.post(name: GlassKeys.didChangeNotification, object: nil)
        }
        UserDefaults.standard.set(GlassPreference.solid.rawValue, forKey: GlassKeys.style)
        NotificationCenter.default.post(name: GlassKeys.didChangeNotification, object: nil)
        lightWin.displayIfNeeded()
        for vertical in [true, false] {
            let strip = ToolStrip(vertical: vertical)
            XCTAssertFalse(strip.subviews.contains { $0 is NSGlassEffectView })
            XCTAssertNotNil(strip.subviews.first?.layer?.backgroundColor)
        }
        XCTAssertNil(lightGlass.superview)
        XCTAssertNil(lightBannerGlass.superview)
        let lightSolidBG = try XCTUnwrap(lightCanvas.tools.marks.subviews.first?.layer?.backgroundColor)
        let lightSolidColor = try XCTUnwrap(NSColor(cgColor: lightSolidBG)?.usingColorSpace(.sRGB))
        let expectedLight = brandSolidSurface(for: NSAppearance(named: .aqua)!).usingColorSpace(.sRGB)!
        XCTAssertEqual(lightSolidColor.redComponent, expectedLight.redComponent, accuracy: 0.02)
        XCTAssertEqual(lightSolidColor.greenComponent, expectedLight.greenComponent, accuracy: 0.02)

        lightWin.appearance = NSAppearance(named: .darkAqua)
        lightWin.displayIfNeeded()
        let darkSolidBG = try XCTUnwrap(lightCanvas.tools.marks.subviews.first?.layer?.backgroundColor)
        let darkSolidColor = try XCTUnwrap(NSColor(cgColor: darkSolidBG)?.usingColorSpace(.sRGB))
        let expectedDark = brandSolidSurface(for: NSAppearance(named: .darkAqua)!).usingColorSpace(.sRGB)!
        XCTAssertEqual(darkSolidColor.redComponent, expectedDark.redComponent, accuracy: 0.02)
        XCTAssertEqual(darkSolidColor.greenComponent, expectedDark.greenComponent, accuracy: 0.02)

        UserDefaults.standard.set(GlassPreference.glass.rawValue, forKey: GlassKeys.style)
        NotificationCenter.default.post(name: GlassKeys.didChangeNotification, object: nil)
        lightWin.displayIfNeeded()
        XCTAssertTrue(lightGlass.superview === lightCanvas.tools.marks)
        XCTAssertNil(lightGlass.tintColor)
        XCTAssertTrue(lightBannerGlass.superview === lightCanvas.tools.sizePill)
        XCTAssertNil(lightBannerGlass.tintColor)

        // White and Black ink swatches keep distinct non-template vector images with adaptive rims.
        let whiteInk = Ink.palette.first { $0.name == "White" } ?? Ink.palette[0]
        lightCanvas.setInk(whiteInk)
        lightWin.appearance = NSAppearance(named: .aqua)
        lightWin.displayIfNeeded()
        let colorBtn = try XCTUnwrap(lightCanvas.tools.marks.subviews.first?.subviews.compactMap { $0 as? ToolButton }
            .first { $0.toolTip == "Color" }
            ?? {
                var stack: [NSView] = [lightCanvas.tools.marks]
                while let v = stack.popLast() {
                    if let btn = v as? ToolButton, btn.toolTip == "Color" { return btn }
                    stack.append(contentsOf: v.subviews)
                }
                return nil
            }())
        let swatchImgView = try XCTUnwrap(colorBtn.subviews.compactMap { $0 as? NSImageView }.first)
        XCTAssertNotNil(swatchImgView.image)
        XCTAssertFalse(swatchImgView.image?.isTemplate ?? true)

        // Resizing a selected Callout must expand its bubble height to keep text legible.
        canvas.setFrameSize(CGSize(width: 400, height: 260))
        let longText = "Callout text stays crisp when resized larger"
        let baseMark = Annotation(
            tool: .callout,
            points: [CGPoint(x: 40, y: 40), CGPoint(x: 160, y: 78)],
            ink: Ink.palette[0],
            width: 3,
            text: longText,
            controlPoint: CGPoint(x: 60, y: 92),
            filledStyle: true
        )
        doc.append(baseMark)
        doc.selectedAnnotationID = baseMark.id
        canvas.setWidth(14)
        let updated = try XCTUnwrap(doc.annotation(for: baseMark.id))
        XCTAssertGreaterThan(updated.calloutBubbleBox.height, 38)

        // Wrapped .text preserves bounded width after commit; smooth .pen/.marker render cleanly.
        let white = Ink.palette.first { $0.name == "White" } ?? Ink.palette[0]
        let wrappedText = Annotation(
            tool: .text,
            points: [CGPoint(x: 20, y: 20)],
            ink: white,
            width: 4,
            text: "Wrapping long sentence cleanly inside capture bounds",
            filledStyle: true,
            textMaxWidth: 110
        )
        XCTAssertLessThanOrEqual(wrappedText.boundingBox.width, 130)
        XCTAssertGreaterThan(wrappedText.boundingBox.height, 40)

        let smoothPen = Annotation(
            tool: .pen,
            points: [CGPoint(x: 10, y: 200), CGPoint(x: 60, y: 180), CGPoint(x: 120, y: 220), CGPoint(x: 180, y: 195)],
            ink: Ink.palette[0],
            width: 4
        )
        let smoothMarker = Annotation(
            tool: .marker,
            points: [CGPoint(x: 20, y: 230), CGPoint(x: 100, y: 230), CGPoint(x: 180, y: 230)],
            ink: Ink.palette[1],
            width: 4
        )
        doc.append(wrappedText)
        doc.append(smoothPen)
        doc.append(smoothMarker)
        let rendered = try doc.rendered()
        XCTAssertEqual(rendered.width, 400)
        XCTAssertEqual(rendered.height, 260)

        // Custom solid color backdrop renders accurately and respects light/dark rim detection.
        let customWhite = CanvasBackdrop(enabled: true, customRGB: [0.96, 0.96, 0.98, 1])
        XCTAssertTrue(customWhite.isLightBackground)
        let customNavy = CanvasBackdrop(enabled: true, padding: 20, customRGB: [0.06, 0.12, 0.28, 1])
        XCTAssertFalse(customNavy.isLightBackground)
        let framedDoc = MarkupDocument(source: source, selection: crop)
        framedDoc.backdrop = customNavy
        let framedCG = try framedDoc.rendered()
        let px = pixel(framedCG, x: 4, y: 4)
        XCTAssertEqual(Int(px[2]), 71, accuracy: 8)
    }

    @MainActor func testResolutionPillCenteringMagnifierWidthSettingsClassificationAndShareMenu() throws {
        _ = NSApplication.shared
        // 1. GlassPillBanner centers text vertically inside a dedicated host subview (never stretched to full pill height).
        let pill = GlassPillBanner()
        pill.update(text: "1400 × 580", font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold))
        let pillGlass = try XCTUnwrap(pill.subviews.compactMap { $0 as? NSGlassEffectView }.first)
        let pillHost = try XCTUnwrap(pillGlass.contentView)
        XCTAssertFalse(pillHost is NSTextField)
        let pillLabel = try XCTUnwrap(pillHost.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertGreaterThan(pillLabel.frame.minY, 1)
        XCTAssertLessThan(pillLabel.frame.maxY, pill.bounds.height - 1)
        XCTAssertEqual(pillLabel.frame.midY, pill.bounds.midY, accuracy: 1.5)

        // 2. MagnifierLoupeView accommodates full 1920x1080 coordinates without overflowing its badge pill.
        let largeSrc = fixture(1920, 1080)
        let loupe = MagnifierLoupeView(source: largeSrc)
        loupe.update(sourcePoint: CGPoint(x: 1919, y: 1079), viewPoint: CGPoint(x: 400, y: 300), in: CGRect(x: 0, y: 0, width: 1200, height: 800))
        XCTAssertGreaterThan(loupe.frame.width, 110)

        // 3. Settings classification, missing controls (filenamePrefix, historyLimit), resetCapture/resetEditor scopes, and share menu wiring.
        XCTAssertEqual(SettingsPane.allCases, [.general, .permissions, .appearance, .capture, .recording, .editor, .export, .shortcuts])
        XCTAssertEqual(EditorSettingsGroup.allCases, [.actionStrip, .markupTools, .toolEffects])

        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = StudioState(defaults: defaults)

        for group in EditorSettingsGroup.allCases {
            state.editorGroup = group
            let editorHost = NSHostingController(rootView: EditorPreferencesView(state: state))
            XCTAssertGreaterThan(editorHost.view.fittingSize.height, 180)
        }

        state.functions.filenamePrefix = "CustomShot"
        state.functions.quickAccessOverlay = true
        state.functions.quickAccessCorner = .bottomLeft
        state.functions.primaryAction = .pin
        state.functions.spotlightShape = .ellipse
        state.functions.blurFrosted = true
        state.functions.historyLimit = 10
        for i in 0..<15 {
            state.record(URL(fileURLWithPath: "/tmp/shot-\(i).png"), image: fixture())
        }
        XCTAssertEqual(state.saved.count, 10)

        state.resetEditor()
        XCTAssertTrue(state.functions.quickAccessOverlay)
        XCTAssertEqual(state.functions.primaryAction, .copy)
        XCTAssertEqual(state.functions.spotlightShape, .roundedRect)
        XCTAssertFalse(state.functions.blurFrosted)

        state.resetCapture()
        XCTAssertFalse(state.functions.quickAccessOverlay)
        XCTAssertEqual(state.functions.quickAccessCorner, .bottomRight)

        state.resetExport()
        XCTAssertEqual(state.functions.filenamePrefix, "Stillframe")
        XCTAssertFalse(ImageFile.suggestedName(prefix: "Team/UI:Shot").contains("/"))
        XCTAssertFalse(ImageFile.suggestedName(prefix: "Team/UI:Shot").contains(":"))

        let canvas = EditorCanvas(document: MarkupDocument(source: fixture(320, 240)), presentation: .display, defaults: makeIsolatedDefaults())
        let shareMenu = canvas.tools.buildShareMenu()
        XCTAssertTrue(shareMenu.items.contains { $0.title == "Upload Link" })
        XCTAssertTrue(shareMenu.items.contains { $0.title == "Combine with Images" })
    }

    @MainActor func testCanvasDragSnapGuidesAndScreenCapturePermissionState() throws {
        _ = NSApplication.shared
        // 1. Access check mirrors CGPreflightScreenCaptureAccess cleanly without custom modal prompts
        let suite = "StillframeTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = StudioState(defaults: defaults)
        let app = AppController(state: state)
        app.refreshAccess()
        XCTAssertEqual(state.hasAccess, CGPreflightScreenCaptureAccess())
        if CGPreflightScreenCaptureAccess() {
            XCTAssertTrue(app.requestAccess())
        }

        // 2. Shift-constrained square selection & corner resize
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let square = EditorCanvas.constrainedSelectionRect(
            from: CGPoint(x: 20, y: 20),
            to: CGPoint(x: 160, y: 90),
            shiftHeld: true,
            bounds: bounds
        )
        XCTAssertEqual(square, CGRect(x: 20, y: 20, width: 70, height: 70))

        let resizedCorner = EditorCanvas.constrainedResizeRect(
            CGRect(x: 20, y: 20, width: 80, height: 60),
            grip: .bottomRight,
            to: CGPoint(x: 150, y: 110),
            shiftHeld: true,
            bounds: bounds
        )
        XCTAssertEqual(resizedCorner.width, resizedCorner.height)
        XCTAssertEqual(resizedCorner, CGRect(x: 20, y: 20, width: 90, height: 90))

        // 3. Canvas Spacebar pan during selection drag & center-snap guides
        func makePointer(_ type: NSEvent.EventType, _ viewPoint: CGPoint, in canvas: EditorCanvas, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            let winPoint = canvas.convert(viewPoint, to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type,
                location: winPoint,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: canvas.window?.windowNumber ?? 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            ))
        }

        func makeKey(_ type: NSEvent.EventType, keyCode: UInt16, in canvas: EditorCanvas) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: type,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: canvas.window?.windowNumber ?? 0,
                context: nil,
                characters: keyCode == 49 ? " " : "",
                charactersIgnoringModifiers: keyCode == 49 ? " " : "",
                isARepeat: false,
                keyCode: keyCode
            ))
        }

        let source = fixture(400, 300)
        var fn = FunctionConfig.default
        fn.showCrosshair = true
        let doc = MarkupDocument(source: source, logicalScale: 1)
        let canvas = EditorCanvas(document: doc, presentation: .display, functions: fn, defaults: makeIsolatedDefaults())
        let win = EditorWindow(contentRect: CGRect(x: -1400, y: 100, width: 400, height: 300),
                               styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = canvas
        defer { win.close() }
        canvas.layoutSubtreeIfNeeded()

        // Start selection drag from (40,40) -> (140,120) => 100x80
        canvas.mouseDown(with: try makePointer(.leftMouseDown, CGPoint(x: 40, y: 40), in: canvas))
        canvas.mouseDragged(with: try makePointer(.leftMouseDragged, CGPoint(x: 140, y: 120), in: canvas))
        XCTAssertEqual(doc.selection, CGRect(x: 40, y: 40, width: 100, height: 80))

        // Hold Space and drag to pan selection by (+30, +20) keeping exact size 100x80
        canvas.keyDown(with: try makeKey(.keyDown, keyCode: 49, in: canvas))
        canvas.mouseDragged(with: try makePointer(.leftMouseDragged, CGPoint(x: 140, y: 120), in: canvas))
        canvas.mouseDragged(with: try makePointer(.leftMouseDragged, CGPoint(x: 170, y: 140), in: canvas))
        XCTAssertEqual(doc.selection, CGRect(x: 70, y: 60, width: 100, height: 80))

        // Release Space -> continues resizing from shifted start (70,60), render overlay cleanly
        canvas.keyUp(with: try makeKey(.keyUp, keyCode: 49, in: canvas))
        canvas.mouseDragged(with: try makePointer(.leftMouseDragged, CGPoint(x: 190, y: 160), in: canvas))
        canvas.displayIfNeeded()
        XCTAssertEqual(doc.selection, CGRect(x: 70, y: 60, width: 120, height: 100))
        canvas.mouseUp(with: try makePointer(.leftMouseUp, CGPoint(x: 190, y: 160), in: canvas))

        // Drag selection near center of 400x300 (center = (200,150), origin for 120x100 = (140,100))
        canvas.mouseDown(with: try makePointer(.leftMouseDown, CGPoint(x: 130, y: 110), in: canvas))
        canvas.mouseDragged(with: try makePointer(.leftMouseDragged, CGPoint(x: 198, y: 149), in: canvas))
        XCTAssertEqual(doc.selection, CGRect(x: 140, y: 100, width: 120, height: 100))
        XCTAssertEqual(canvas.alignmentGuidePoints.x, 200)
        XCTAssertEqual(canvas.alignmentGuidePoints.y, 150)
        canvas.displayIfNeeded()

        // Option disables snap
        canvas.mouseDragged(with: try makePointer(.leftMouseDragged, CGPoint(x: 198, y: 149), in: canvas, flags: [.option]))
        XCTAssertNil(canvas.alignmentGuidePoints.x)
        XCTAssertNil(canvas.alignmentGuidePoints.y)
        canvas.mouseUp(with: try makePointer(.leftMouseUp, CGPoint(x: 198, y: 149), in: canvas, flags: [.option]))
        XCTAssertNil(canvas.alignmentGuidePoints.x)

        // Annotation center-snap inside selection (selection mid = (198,149))
        let mark = Annotation(tool: .rectangle, points: [CGPoint(x: 150, y: 120), CGPoint(x: 170, y: 140)], ink: Ink.palette[0], width: 2)
        doc.append(mark)
        canvas.setTool(.select)
        canvas.mouseDown(with: try makePointer(.leftMouseDown, CGPoint(x: 160, y: 130), in: canvas))
        canvas.mouseDragged(with: try makePointer(.leftMouseDragged, CGPoint(x: 196, y: 148), in: canvas))
        let moved = try XCTUnwrap(doc.annotation(for: mark.id))
        let crop = try XCTUnwrap(doc.selection)
        XCTAssertEqual(moved.boundingBox.midX, crop.midX, accuracy: 0.5)
        XCTAssertEqual(moved.boundingBox.midY, crop.midY, accuracy: 0.5)
        XCTAssertNotNil(canvas.alignmentGuidePoints.x)
        XCTAssertNotNil(canvas.alignmentGuidePoints.y)
        canvas.mouseUp(with: try makePointer(.leftMouseUp, CGPoint(x: 196, y: 148), in: canvas))
        XCTAssertNil(canvas.alignmentGuidePoints.x)
    }
}
