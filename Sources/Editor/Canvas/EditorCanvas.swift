import AppKit
import SwiftUI

enum Drag {
    case pendingAuto(CGPoint, CGPoint, WindowTarget?)
    case select(CGPoint, CGRect?)
    case move(CGPoint, CGPoint)
    case resize(Grip, CGRect)
    case moveAnnotation(UUID, CGPoint, Annotation)
    case annotationHandle(UUID, AnnotationHandle, Annotation)
    case mark
}

final class EditorCanvas: NSView, NSTextFieldDelegate {
    let document: MarkupDocument
    let presentation: CanvasLayout
    let autoDetect: Bool
    var isRecordingSelection = false
    let defaults: UserDefaults
    var functions: FunctionConfig
    var shortcuts: ShortcutConfig
    var targets: [WindowTarget]?
    var hoverWindow: WindowTarget?
    var cursorPoint: CGPoint?
    var tracking: NSTrackingArea?
    var drag: Drag?
    var draft: Annotation?
    var textField: NSTextField?
    var textMark: Annotation?
    var editingAnnotationID: UUID?

    static let strokeWidthRange: ClosedRange<CGFloat> = 1...24

    private var glassBackgroundView: NSView?
    let backdropView: BackdropView
    lazy var overlayView = OverlayView(owner: self)
    lazy var magnifierView = MagnifierLoupeView(source: document.source)
    let glassContainer = PassThroughGlassContainer()
    let glassHost = FlippedHostView()
    var lastCursorTag: String?
    var scrollDeltaAccumulator: CGFloat = 0
    var transientHudText: String?
    var transientHudTask: Task<Void, Never>?
    var activeAlignmentGuides: (x: CGFloat?, y: CGFloat?) = (nil, nil)
    var spaceKeyDown = false
    var spacePanLastSource: CGPoint?

    var busyText: String? { didSet { refresh() } }
    private(set) var tool = MarkTool.select
    private(set) var ink: Ink
    private(set) var strokeWidth: CGFloat
    private(set) var blurShape: RegionShape = .roundedRect
    private(set) var blurFrosted: Bool = false
    private(set) var blurStrength: CGFloat = 4
    private(set) var spotlightShape: RegionShape = .roundedRect
    private(set) var spotlightSoftBackdrop: Bool = true
    private(set) var spotlightTintActive: Bool = false
    private(set) var spotlightStrength: CGFloat = 4
    private(set) lazy var tools = EditorTools(canvas: self, functions: functions, shortcuts: shortcuts)
    var selectedAnnotation: Annotation? { document.annotation(for: document.selectedAnnotationID) }
    var onAction: ((EditorCanvas, EditorAction) -> Void)?
    var onWindow: ((CGWindowID) -> Void)?
    var onSelection: ((EditorCanvas) -> Void)?
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { presentation == .display }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(document: MarkupDocument, presentation: CanvasLayout, targets: [WindowTarget]? = nil,
         autoDetect: Bool = false, functions: FunctionConfig = .default,
         shortcuts: ShortcutConfig = .default, defaults: UserDefaults = .standard) {
        self.document = document
        self.presentation = presentation
        self.targets = targets
        self.autoDetect = autoDetect
        self.functions = functions
        self.shortcuts = shortcuts
        self.defaults = defaults
        let width = defaults.double(forKey: "strokeWidth")
        strokeWidth = Self.strokeWidthRange.contains(CGFloat(width)) ? CGFloat(width).rounded() : 4
        blurShape = functions.blurShape
        blurFrosted = functions.blurFrosted
        blurStrength = min(max(functions.blurStrength.rounded(), Self.strokeWidthRange.lowerBound), Self.strokeWidthRange.upperBound)
        spotlightShape = functions.spotlightShape
        spotlightSoftBackdrop = functions.spotlightSoftBackdrop
        spotlightTintActive = functions.spotlightTintedBorder
        spotlightStrength = min(max(functions.spotlightStrength.rounded(), Self.strokeWidthRange.lowerBound), Self.strokeWidthRange.upperBound)
        if let stored = defaults.array(forKey: "inkRGB") as? [Double], stored.count == 3 {
            ink = Ink.palette.first { [$0.r, $0.g, $0.b] == stored } ??
                Ink(name: "Custom", r: stored[0], g: stored[1], b: stored[2])
        } else { ink = Ink.palette[0] }
        backdropView = BackdropView(source: document.source, crisp: presentation == .display)
        super.init(frame: .zero)
        wantsLayer = true

        if presentation == .fitted {
            let effect = NSHostingView(rootView: StudioWindowBackdrop())
            effect.sizingOptions = []
            addSubview(effect)
            glassBackgroundView = effect
        }
        addSubview(backdropView)
        addSubview(overlayView)
        addSubview(magnifierView)

        glassContainer.spacing = 0
        glassContainer.contentView = glassHost
        addSubview(glassContainer)

        glassHost.addSubview(tools.hudPill)
        glassHost.addSubview(tools.sizePill)
        glassHost.addSubview(tools.marks)
        glassHost.addSubview(tools.actions)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Screenshot editor")
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { transientHudTask?.cancel() }

    var isWindowPicking: Bool {
        targets != nil && document.selection == nil
    }
    var imageScaleX: CGFloat { scaleX }

    var cachedLayout: (bounds: CGRect, selection: CGRect?, backdrop: CanvasBackdrop, imageRect: CGRect)?

    var imageRect: CGRect {
        if let cachedLayout,
           cachedLayout.bounds == bounds,
           cachedLayout.selection == document.selection,
           cachedLayout.backdrop == document.backdrop {
            return cachedLayout.imageRect
        }
        let computed = computeImageRect()
        cachedLayout = (bounds, document.selection, document.backdrop, computed)
        return computed
    }

    func computeImageRect() -> CGRect {
        if presentation == .display {
            if document.backdrop.enabled, let crop = document.selection {
                let sourceFrame = frameSourceRect(for: crop)
                let margin: CGFloat = 44
                let safeBounds = bounds.insetBy(dx: margin, dy: margin)
                let previewScale = max(0.0001, bounds.width / max(1, document.bounds.width))
                if sourceFrame.minX * previewScale < margin || sourceFrame.minY * previewScale < margin ||
                    sourceFrame.maxX * previewScale > bounds.width - margin || sourceFrame.maxY * previewScale > bounds.height - margin {
                    let room = CGRect(
                        x: max(12, safeBounds.minX),
                        y: max(12, safeBounds.minY),
                        width: max(40, safeBounds.width),
                        height: max(40, safeBounds.height)
                    )
                    let totalSource = document.bounds.union(sourceFrame)
                    let factor = max(0.0001, min(room.width / max(1, totalSource.width), room.height / max(1, totalSource.height)))
                    let totalW = totalSource.width * factor
                    let totalH = totalSource.height * factor
                    let originX = bounds.midX - totalW / 2
                    let originY = bounds.midY - totalH / 2
                    return CGRect(
                        x: originX - totalSource.minX * factor,
                        y: originY - totalSource.minY * factor,
                        width: document.bounds.width * factor,
                        height: document.bounds.height * factor
                    )
                }
            }
            return bounds
        }
        if document.backdrop.enabled {
            let crop = document.selection ?? document.bounds
            let geom = document.backdrop.outputGeometry(for: crop.size, scale: document.logicalScale)
            let sourceFrame = CGRect(
                x: crop.minX - geom.contentRect.minX,
                y: crop.minY - geom.contentRect.minY,
                width: geom.canvasSize.width,
                height: geom.canvasSize.height
            )
            let totalSource = document.bounds.union(sourceFrame)
            let room = bounds.insetBy(dx: min(74, bounds.width * 0.10), dy: min(74, bounds.height * 0.12))
            let factor = max(0.0001, min(room.width / max(1, totalSource.width), room.height / max(1, totalSource.height)))
            let totalW = totalSource.width * factor
            let totalH = totalSource.height * factor
            let originX = bounds.midX - totalW / 2
            let originY = bounds.midY - totalH / 2
            return CGRect(
                x: originX - totalSource.minX * factor,
                y: originY - totalSource.minY * factor,
                width: document.bounds.width * factor,
                height: document.bounds.height * factor
            )
        }
        let room = bounds.insetBy(dx: min(96, bounds.width * 0.08), dy: min(88, bounds.height * 0.12))
        let factor = max(0.0001, min(room.width / document.bounds.width, room.height / document.bounds.height))
        let w = factor * document.bounds.width, h = factor * document.bounds.height
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
    func frameSourceRect(for crop: CGRect) -> CGRect {
        let geom = document.backdrop.outputGeometry(for: crop.size, scale: document.logicalScale)
        return CGRect(
            x: crop.minX - geom.contentRect.minX,
            y: crop.minY - geom.contentRect.minY,
            width: geom.canvasSize.width,
            height: geom.canvasSize.height
        )
    }
    var scaleX: CGFloat { max(0.0001, imageRect.width / document.bounds.width) }
    var scaleY: CGFloat { max(0.0001, imageRect.height / document.bounds.height) }
    func sourcePoint(_ p: CGPoint) -> CGPoint {
        document.bounds.clampedPoint(CGPoint(x: (p.x - imageRect.minX) / scaleX, y: (p.y - imageRect.minY) / scaleY))
    }
    func viewRect(_ r: CGRect) -> CGRect {
        CGRect(x: imageRect.minX + r.minX * scaleX, y: imageRect.minY + r.minY * scaleY,
               width: r.width * scaleX, height: r.height * scaleY)
    }

    func setTool(_ value: MarkTool) {
        finishText()
        if value != .select {
            document.selectedAnnotationID = nil
        }
        tool = value
        window?.makeFirstResponder(self)
        refresh()
    }

    func setInk(_ value: Ink, keepTextEditing: Bool = false, coalesce: Bool = false) {
        if !keepTextEditing {
            finishText()
        }
        ink = value
        defaults.set([value.r, value.g, value.b], forKey: "inkRGB")
        if keepTextEditing, let field = textField, var mark = textMark {
            mark.ink = value
            textMark = mark
            let useFilled = mark.tool == .callout || mark.filledStyle
            field.backgroundColor = Self.inlineTextBackdrop(filledStyle: useFilled, ink: value)
            field.textColor = useFilled ? value.contrastingTextColor : value.color
            overlayView.needsDisplay = true
        }
        if tool == .spotlight {
            spotlightTintActive = true
        }
        if let selected = selectedAnnotation {
            var updated = selected
            updated.ink = value
            if selected.tool == .spotlight {
                updated.tintedBorder = true
            }
            document.replaceAnnotation(id: selected.id, with: updated, recordUndo: true, coalesce: coalesce)
        }
        refresh()
    }

    func setBackdrop(_ next: CanvasBackdrop) {
        document.backdrop = next
        needsLayout = true
        layoutSubtreeIfNeeded()
        refresh()
    }

    func setRegionShape(_ shape: RegionShape, for targetTool: MarkTool) {
        if targetTool == .blur {
            blurShape = shape
        } else if targetTool == .spotlight {
            spotlightShape = shape
        }
        if let selected = selectedAnnotation, selected.tool == targetTool {
            var updated = selected
            updated.shape = shape
            document.replaceAnnotation(id: selected.id, with: updated, recordUndo: true)
            refresh()
        } else if targetTool == .blur || targetTool == .spotlight {
            if tool != targetTool { setTool(targetTool) }
        }
        showTransientHUD("\(targetTool.title) · \(shape.title)")
    }

    func setBlurFrosted(_ enabled: Bool) {
        blurFrosted = enabled
        if let selected = selectedAnnotation, selected.tool == .blur {
            var updated = selected
            updated.frostedStyle = enabled
            document.replaceAnnotation(id: selected.id, with: updated, recordUndo: true)
            refresh()
        } else if tool != .blur {
            setTool(.blur)
        }
        showTransientHUD(enabled ? "Blur · Frosted Glass" : "Blur · Smooth Gaussian")
    }

    func effectiveStrength(for targetTool: MarkTool) -> CGFloat {
        switch targetTool {
        case .blur: return blurStrength
        case .spotlight: return spotlightStrength
        default: return strokeWidth
        }
    }

    func setSpotlightTintedBorder(_ enabled: Bool) {
        spotlightTintActive = enabled
        if let selected = selectedAnnotation, selected.tool == .spotlight {
            var updated = selected
            updated.tintedBorder = enabled
            document.replaceAnnotation(id: selected.id, with: updated, recordUndo: true)
            refresh()
        } else if tool != .spotlight {
            setTool(.spotlight)
        }
        showTransientHUD(enabled ? "Spotlight · Tinted Border" : "Spotlight · Neutral Border")
    }

    func setSpotlightSoftBackdrop(_ enabled: Bool) {
        spotlightSoftBackdrop = enabled
        if let selected = selectedAnnotation, selected.tool == .spotlight {
            var updated = selected
            updated.softBackdrop = enabled
            document.replaceAnnotation(id: selected.id, with: updated, recordUndo: true)
            refresh()
        } else if tool != .spotlight {
            setTool(.spotlight)
        }
        showTransientHUD(enabled ? "Spotlight · Soft Blur On" : "Spotlight · Soft Blur Off")
    }

    func applyCropAspectRatio(_ ratio: CropAspectRatio) {
        if ratio == .free {
            document.selection = document.bounds
            refresh()
            showTransientHUD("Crop · Full Image")
            return
        }
        guard let targetRatio = ratio.ratio, let current = document.selection,
              current.width >= 4, current.height >= 4 else { return }
        let center = CGPoint(x: current.midX, y: current.midY)
        var newW = current.width
        var newH = newW / targetRatio
        if newH > document.bounds.height {
            newH = current.height
            newW = newH * targetRatio
        }
        if newW > document.bounds.width {
            newW = document.bounds.width
            newH = newW / targetRatio
        }
        let x = min(max(0, center.x - newW / 2), document.bounds.width - newW)
        let y = min(max(0, center.y - newH / 2), document.bounds.height - newH)
        document.selection = CGRect(x: x.rounded(), y: y.rounded(), width: newW.rounded(), height: newH.rounded())
        refresh()
        let dims = formattedDimensions(for: document.selection ?? current)
        showTransientHUD("Crop · \(ratio.title) (\(dims.width)×\(dims.height))")
    }

    func exportTemporaryDragFile() -> URL? {
        finishText()
        guard var image = try? document.snapshot.rendered() else { return nil }
        if functions.downscaleTo1x && document.logicalScale > 1.01 {
            image = MarkupSnapshot.downscale(image, factor: document.logicalScale)
        }
        return try? ImageStitcher.writeTemporaryDragFile(
            image,
            format: .png,
            quality: functions.exportQuality.value,
            prefix: functions.filenamePrefix
        )
    }

    func setWidth(_ value: CGFloat, keepTextEditing: Bool = false, showHUD: Bool = false, coalesce: Bool = false, targetTool: MarkTool? = nil) {
        let clamped = min(max(value.rounded(), Self.strokeWidthRange.lowerBound), Self.strokeWidthRange.upperBound)
        if !keepTextEditing {
            finishText()
        }
        let resolvedTool = targetTool ?? selectedAnnotation?.tool ?? tool
        if resolvedTool == .blur {
            blurStrength = clamped
        } else if resolvedTool == .spotlight {
            spotlightStrength = clamped
        } else if clamped != strokeWidth {
            strokeWidth = clamped
            defaults.set(Double(clamped), forKey: "strokeWidth")
        }
        if let selected = selectedAnnotation {
            var updated = selected
            updated.width = clamped / scaleX
            if selected.tool == .blur || selected.tool == .spotlight {
                updated.strength = clamped
            } else if selected.tool == .callout, let crop = document.selection {
                let baseBubble = updated.calloutBubbleBox
                updated.points = [baseBubble.origin, CGPoint(x: baseBubble.maxX, y: baseBubble.maxY)]
                let expanded = Annotation.expandedCalloutGeometry(for: updated.text, mark: updated, within: crop)
                updated.points = expanded.points
                updated.controlPoint = expanded.controlPoint
            }
            document.replaceAnnotation(id: selected.id, with: updated, recordUndo: true, coalesce: coalesce)
            refresh()
        }
        if keepTextEditing, let field = textField, let mark = textMark {
            let updated = Annotation(
                id: mark.id, tool: mark.tool, points: mark.points, ink: mark.ink,
                width: clamped / scaleX, text: mark.text, controlPoint: mark.controlPoint,
                filledStyle: mark.filledStyle, counterNumber: mark.counterNumber,
                shape: mark.shape, strength: mark.strength, softBackdrop: mark.softBackdrop,
                frostedStyle: mark.frostedStyle, tintedBorder: mark.tintedBorder,
                textMaxWidth: mark.textMaxWidth
            )
            textMark = updated
            if mark.tool == .callout {
                let currentText = field.currentEditor()?.string ?? field.stringValue
                syncCalloutFieldLayout(field: field, text: currentText)
                overlayView.needsDisplay = true
            } else {
                let fontSize = updated.fontSize * scaleX
                field.font = .systemFont(ofSize: fontSize, weight: .semibold)
                let currentText = field.currentEditor()?.string ?? field.stringValue
                syncPlainTextFieldLayout(field: field, text: currentText)
            }
        }
        if showHUD {
            showTransientSizeHUD()
        }
    }

    func sizeHUDLabel(for targetTool: MarkTool) -> String {
        let widthInt = Int(strokeWidth.rounded())
        if targetTool == .text {
            let px = Int(Annotation(tool: .text, points: [], ink: ink, width: strokeWidth / scaleX).fontSize.rounded())
            return "\(targetTool.title) · \(widthInt) pt (\(px) px)"
        }
        if targetTool == .callout {
            let px = Int(Annotation(tool: .callout, points: [], ink: ink, width: strokeWidth / scaleX).calloutBaseFontSize.rounded())
            return "\(targetTool.title) · \(widthInt) pt (\(px) px)"
        }
        if targetTool == .blur {
            let active = selectedAnnotation?.tool == .blur ? (selectedAnnotation?.strength ?? blurStrength) : blurStrength
            return "Blur · \(Annotation.blurPercent(for: active))%"
        }
        if targetTool == .spotlight {
            let active = selectedAnnotation?.tool == .spotlight ? (selectedAnnotation?.strength ?? spotlightStrength) : spotlightStrength
            return "Spotlight · \(Annotation.spotlightDimPercent(for: active))% dim"
        }
        let name = targetTool == .select ? "Stroke" : targetTool.title
        return "\(name) · \(widthInt) pt"
    }

    func showTransientHUD(_ message: String, durationSeconds: Double = 1.6) {
        showTransientSizeHUD(message, durationSeconds: durationSeconds)
    }

    func showTransientSizeHUD(_ customMessage: String? = nil, durationSeconds: Double = 1.0) {
        transientHudTask?.cancel()
        transientHudText = customMessage ?? sizeHUDLabel(for: selectedAnnotation?.tool ?? tool)
        positionFloatingUI()
        let nanos = UInt64(max(0.2, durationSeconds) * 1_000_000_000)
        transientHudTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            self.transientHudText = nil
            self.positionFloatingUI()
        }
    }

    func undoMark() { finishText(); document.undo(); refresh() }
    func redoMark() { finishText(); document.redo(); refresh() }
    func perform(_ action: EditorAction) {
        finishText()
        if action == .backdrop {
            tools.showBackdropPopover()
            return
        }
        tools.closePopovers()
        onAction?(self, action)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            tools.closePopovers()
            spaceKeyDown = false
            spacePanLastSource = nil
            activeAlignmentGuides = (nil, nil)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    var isCrosshairVisible: Bool { !overlayView.crosshairH.isHidden && !overlayView.crosshairV.isHidden }
    var crosshairPoint: CGPoint? {
        guard isCrosshairVisible else { return nil }
        return CGPoint(x: overlayView.crosshairV.frame.minX, y: overlayView.crosshairH.frame.minY)
    }
    var alignmentGuidePoints: (x: CGFloat?, y: CGFloat?) { activeAlignmentGuides }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        if let scale = window?.backingScaleFactor {
            backdropView.layer?.contentsScale = scale
        }
        refresh()
        syncPointerFromWindowIfNeeded()
    }

    override func layout() {
        super.layout()
        glassBackgroundView?.frame = bounds
        backdropView.frame = imageRect
        let physicalScale = scaleX * (window?.backingScaleFactor ?? 1)
        backdropView.layer?.magnificationFilter = (presentation == .display || abs(physicalScale - 1) < 0.02) ? .nearest : .linear
        overlayView.frame = bounds
        glassContainer.frame = bounds
        glassHost.frame = bounds
        syncPointerFromWindowIfNeeded()
        updateCrosshairAndMagnifier()
        positionFloatingUI()
    }

    func syncPointerFromWindowIfNeeded() {
        guard cursorPoint == nil, let window, window.isVisible, bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point) else { return }
        updatePointer(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate], owner: self)
        addTrackingArea(tracking!)
    }

    func refresh() {
        tools.refresh()
        positionFloatingUI()
        overlayView.needsDisplay = true
        updateCrosshairAndMagnifier()
        window?.invalidateCursorRects(for: self)
    }

    func updateCrosshairAndMagnifier() {
        let canPreselect = document.selection == nil
            && (drag == nil || isPendingAuto)
            && (targets == nil || autoDetect)
        let showGuides = busyText == nil && (canPreselect || isSelectingOrResizing)
        overlayView.updateCrosshair(at: cursorPoint, visible: functions.showCrosshair && showGuides, within: imageRect)

        if functions.showMagnifier && showGuides, let p = cursorPoint, imageRect.contains(p),
           window?.isVisible == true, bounds.width > 120, bounds.height > 120 {
            magnifierView.update(sourcePoint: sourcePoint(p), viewPoint: p, in: bounds)
        } else {
            magnifierView.isHidden = true
        }
    }

    var isPendingAuto: Bool {
        if case .pendingAuto = drag { return true }
        return false
    }

    var isSelectingOrResizing: Bool {
        switch drag {
        case .select, .resize: return true
        default: return false
        }
    }

    var isMovingSelection: Bool {
        if case .move = drag { return true }
        return false
    }

    static func constrainedSelectionRect(from start: CGPoint, to end: CGPoint, shiftHeld: Bool, bounds: CGRect) -> CGRect {
        var adjustedEnd = end
        if shiftHeld {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let minSide = min(abs(dx), abs(dy))
            let maxReachX = dx >= 0 ? bounds.maxX - start.x : start.x - bounds.minX
            let maxReachY = dy >= 0 ? bounds.maxY - start.y : start.y - bounds.minY
            let side = max(0, min(minSide, min(maxReachX, maxReachY)))
            adjustedEnd = CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
        }
        return CGRect(between: start, and: adjustedEnd).integral.intersection(bounds)
    }

    static func constrainedResizeRect(_ box: CGRect, grip: Grip, to p: CGPoint, shiftHeld: Bool, bounds: CGRect) -> CGRect {
        guard shiftHeld else {
            return grip.resized(box, to: p).integral.intersection(bounds)
        }
        let anchor: CGPoint
        switch grip {
        case .topLeft: anchor = CGPoint(x: box.maxX, y: box.maxY)
        case .topRight: anchor = CGPoint(x: box.minX, y: box.maxY)
        case .bottomLeft: anchor = CGPoint(x: box.maxX, y: box.minY)
        case .bottomRight: anchor = CGPoint(x: box.minX, y: box.minY)
        case .top, .right, .bottom, .left:
            return grip.resized(box, to: p).integral.intersection(bounds)
        }
        return constrainedSelectionRect(from: anchor, to: p, shiftHeld: true, bounds: bounds)
    }

    func snappedOrigin(
        rawOrigin: CGPoint,
        size: CGSize,
        within container: CGRect,
        disableSnap: Bool
    ) -> (origin: CGPoint, guides: (x: CGFloat?, y: CGFloat?)) {
        let maxX = max(container.minX, container.maxX - size.width)
        let maxY = max(container.minY, container.maxY - size.height)
        var x = min(max(container.minX, rawOrigin.x), maxX)
        var y = min(max(container.minY, rawOrigin.y), maxY)
        guard !disableSnap else { return (CGPoint(x: x, y: y), (nil, nil)) }

        let threshold = max(3, 5 / max(0.25, scaleX))
        var guideX: CGFloat?
        var guideY: CGFloat?

        let currentMidX = x + size.width / 2
        if abs(currentMidX - container.midX) <= threshold {
            x = min(max(container.minX, container.midX - size.width / 2), maxX)
            guideX = container.midX
        }

        let currentMidY = y + size.height / 2
        if abs(currentMidY - container.midY) <= threshold {
            y = min(max(container.minY, container.midY - size.height / 2), maxY)
            guideY = container.midY
        }

        return (CGPoint(x: x, y: y), (guideX, guideY))
    }

    func formattedDimensions(for rect: CGRect) -> (width: Int, height: Int) {
        let integral = rect.integral
        if functions.downscaleTo1x {
            return (
                max(1, Int((integral.width / document.logicalScale).rounded())),
                max(1, Int((integral.height / document.logicalScale).rounded()))
            )
        }
        return (Int(integral.width), Int(integral.height))
    }

    func positionFloatingUI() {
        let topInset: CGFloat = presentation == .display ? max(20, (window?.screen?.safeAreaInsets.top ?? 0) + 10) : 20
        if let busyText {
            tools.hudPill.update(text: busyText, font: .systemFont(ofSize: 12.5, weight: .medium))
            tools.hudPill.setFrameOrigin(CGPoint(x: bounds.midX - tools.hudPill.frame.width / 2, y: topInset))
            tools.hudPill.setRevealed(true)
        } else if let transientHudText {
            tools.hudPill.update(text: transientHudText, font: .monospacedDigitSystemFont(ofSize: 12.5, weight: .medium))
            tools.hudPill.setFrameOrigin(CGPoint(x: bounds.midX - tools.hudPill.frame.width / 2, y: topInset))
            tools.hudPill.setRevealed(true)
        } else if document.selection == nil && (targets != nil || drag == nil) {
            let prefix = isRecordingSelection ? "Record " : ""
            let text: String
            if autoDetect {
                text = hoverWindow != nil ? "\(prefix)Window · Drag for Area · Esc" : "\(prefix)Screen · Drag for Area · Esc"
            } else {
                text = targets == nil ? "\(prefix)Area · Esc" : "\(prefix)Window · Esc"
            }
            tools.hudPill.update(text: text, font: .systemFont(ofSize: 12.5, weight: .medium))
            tools.hudPill.setFrameOrigin(CGPoint(x: bounds.midX - tools.hudPill.frame.width / 2, y: topInset))
            tools.hudPill.setRevealed(true)
        } else {
            tools.hudPill.setRevealed(false)
        }

        let activeCrop = document.selection ?? hoverWindow?.rect
        if let crop = activeCrop, bounds.height > 80 {
            let rect = viewRect(crop)
            var shouldShow = false
            if document.selection != nil {
                if functions.showSelectionSize, crop.integral.width >= 1, crop.integral.height >= 1 {
                    let dims = formattedDimensions(for: crop)
                    tools.sizePill.update(
                        text: "\(dims.width) × \(dims.height)",
                        font: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
                    )
                    shouldShow = true
                }
            } else if let hoverWindow {
                let text: String
                if autoDetect && functions.showSelectionSize {
                    let dims = formattedDimensions(for: hoverWindow.rect)
                    text = "\(hoverWindow.title) · \(dims.width)×\(dims.height)"
                } else {
                    text = hoverWindow.title
                }
                tools.sizePill.update(
                    text: text,
                    font: .systemFont(ofSize: 11.5, weight: .medium),
                    maxWidth: max(140, bounds.width - 24)
                )
                shouldShow = true
            }
            if shouldShow {
                let anchorRect: CGRect
                if document.selection != nil, document.backdrop.enabled {
                    let outer = viewRect(frameSourceRect(for: crop)).intersection(bounds)
                    anchorRect = outer.isNull ? rect : outer
                } else {
                    anchorRect = rect
                }
                let sw = tools.sizePill.frame.width
                let sh = tools.sizePill.frame.height
                let minTop: CGFloat = presentation == .fitted ? 36 : max(6, (window?.screen?.safeAreaInsets.top ?? 0) + 6)
                let fitsAbove = anchorRect.minY >= sh + minTop + 4
                var sx = fitsAbove ? anchorRect.minX : anchorRect.minX + 8
                sx = max(6, min(sx, bounds.width - sw - 6))
                var sy = fitsAbove ? anchorRect.minY - sh - 6 : max(minTop, anchorRect.minY + 8)
                if !tools.hudPill.isHidden {
                    let hudClearance = tools.hudPill.frame.insetBy(dx: -6, dy: -4)
                    if CGRect(x: sx, y: sy, width: sw, height: sh).intersects(hudClearance) {
                        sy = min(bounds.height - sh - 6, hudClearance.maxY + 2)
                    }
                }
                tools.sizePill.setFrameOrigin(CGPoint(x: sx, y: sy))
                tools.sizePill.setRevealed(true)
            } else {
                tools.sizePill.setRevealed(false)
            }
        } else {
            tools.sizePill.setRevealed(false)
        }

        let marks = tools.marks, actions = tools.actions
        guard let crop = document.selection, !isDraggingSelectionOrMark, busyText == nil, bounds.height > 100 else {
            marks.setRevealed(false); actions.setRevealed(false)
            return
        }
        let stripTopInset: CGFloat = presentation == .fitted ? 38 : 8
        marks.fit(maxHeight: bounds.height - stripTopInset - 8)
        let rawBox = document.backdrop.enabled ? viewRect(frameSourceRect(for: crop)).intersection(bounds) : viewRect(crop)
        let box = rawBox.isNull ? viewRect(crop) : rawBox
        let gap: CGFloat = 10, inset: CGFloat = 8
        let size = marks.frame.size, actionSize = actions.frame.size
        func clampX(_ value: CGFloat, _ width: CGFloat) -> CGFloat { max(inset, min(value, bounds.width - width - inset)) }
        func clampY(_ value: CGFloat, _ height: CGFloat) -> CGFloat { max(stripTopInset, min(value, bounds.height - height - inset)) }
        let right = box.maxX + gap
        let left = box.minX - gap - size.width
        let x = right + size.width + inset <= bounds.width ? right : left >= inset ? left : box.maxX - size.width - gap
        let preferredY = size.height > box.height ? box.midY - size.height / 2 : box.minY
        let y = clampY(preferredY, size.height)
        marks.setFrameOrigin(CGPoint(x: clampX(x, size.width), y: y))

        if tools.isShowingBackdropPopover {
            actions.setFrameOrigin(CGPoint(
                x: clampX(actions.frame.minX, actionSize.width),
                y: clampY(actions.frame.minY, actionSize.height)
            ))
        } else {
            let below = box.maxY + gap
            let above = box.minY - gap - actionSize.height
            let ay = below + actionSize.height + inset <= bounds.height ? below
                : above >= stripTopInset ? above : box.maxY - actionSize.height - gap
            let origin = CGPoint(x: clampX(box.maxX - actionSize.width, actionSize.width),
                                 y: clampY(ay, actionSize.height))
            let clearOfMarks = marks.frame.insetBy(dx: -4, dy: -4)
            let candidates = [
                origin,
                CGPoint(x: marks.frame.minX - gap - actionSize.width, y: origin.y),
                CGPoint(x: marks.frame.maxX + gap, y: origin.y),
                CGPoint(x: origin.x, y: marks.frame.maxY + gap),
                CGPoint(x: origin.x, y: marks.frame.minY - gap - actionSize.height)
            ].map {
                CGPoint(x: clampX($0.x, actionSize.width),
                        y: clampY($0.y, actionSize.height))
            }
            let actionOrigin = candidates.first { !CGRect(origin: $0, size: actionSize).intersects(clearOfMarks) } ?? origin
            actions.setFrameOrigin(actionOrigin)
        }
        marks.setRevealed(true); actions.setRevealed(true)
    }

}
