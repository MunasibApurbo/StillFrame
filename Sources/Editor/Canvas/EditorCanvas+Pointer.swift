import AppKit

extension EditorCanvas {
    func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    func grip(at p: CGPoint, in crop: CGRect) -> Grip? {
        let rect = viewRect(crop)
        return Grip.allCases.min {
            let a = $0.point(in: rect), b = $1.point(in: rect)
            return hypot(a.x - p.x, a.y - p.y) < hypot(b.x - p.x, b.y - p.y)
        }.flatMap { grip in
            let a = grip.point(in: rect)
            return max(abs(a.x - p.x), abs(a.y - p.y)) <= 6 ? grip : nil
        }
    }

    func annotationHandle(at p: CGPoint, for mark: Annotation) -> AnnotationHandle? {
        let sourceP = sourcePoint(p)
        let maxDist = 7.0 / scaleX
        for (handle, pt) in mark.handles() {
            if hypot(pt.x - sourceP.x, pt.y - sourceP.y) <= maxDist {
                return handle
            }
        }
        return nil
    }

    func updatePointer(_ p: CGPoint) {
        cursorPoint = p
        let previousHoverID = hoverWindow?.id
        if isWindowPicking, let targets {
            hoverWindow = targets.first { $0.rect.contains(sourcePoint(p)) }
        } else {
            hoverWindow = nil
        }
        let desiredCursor: (tag: String, cursor: NSCursor)
        if (!tools.actions.isHidden && tools.actions.frame.contains(p))
            || (!tools.marks.isHidden && tools.marks.frame.contains(p)) {
            desiredCursor = ("arrow", .arrow)
        } else if isWindowPicking && hoverWindow != nil {
            desiredCursor = ("hand", .pointingHand)
        } else if let crop = document.selection, let handle = grip(at: p, in: crop) {
            switch handle {
            case .left, .right: desiredCursor = ("lr", .resizeLeftRight)
            case .top, .bottom: desiredCursor = ("ud", .resizeUpDown)
            default: desiredCursor = ("cross", .crosshair)
            }
        } else if tool == .select, let selected = selectedAnnotation, annotationHandle(at: p, for: selected) != nil {
            desiredCursor = ("cross", .crosshair)
        } else if let crop = document.selection, viewRect(crop).contains(p), tool == .select {
            desiredCursor = ("openHand", .openHand)
        } else if tool == .text || tool == .callout {
            desiredCursor = ("ibeam", .iBeam)
        } else {
            desiredCursor = ("cross", .crosshair)
        }
        if lastCursorTag != desiredCursor.tag {
            lastCursorTag = desiredCursor.tag
            desiredCursor.cursor.set()
        }

        updateCrosshairAndMagnifier()
        if isWindowPicking && hoverWindow?.id != previousHoverID {
            overlayView.updateWindowFocus(rect: hoverWindow.map { viewRect($0.rect) })
            positionFloatingUI()
            overlayView.needsDisplay = true
        }
    }

    override func cursorUpdate(with event: NSEvent) { updatePointer(location(event)) }
    override func mouseEntered(with event: NSEvent) { updatePointer(location(event)) }
    override func mouseMoved(with event: NSEvent) { updatePointer(location(event)) }
    override func mouseExited(with event: NSEvent) {
        cursorPoint = nil
        hoverWindow = nil
        updateCrosshairAndMagnifier()
        if isWindowPicking {
            overlayView.updateWindowFocus(rect: nil)
            positionFloatingUI()
            overlayView.needsDisplay = true
        }
    }

    func hitTestAnnotation(at source: CGPoint) -> Annotation? {
        let tolerance = 8 / scaleX
        if let direct = document.annotations.reversed().first(where: { $0.hitTestStroke(source, tolerance: tolerance) }) {
            return direct
        }
        if let container = document.annotations.reversed().first(where: {
            ($0.tool == .rectangle || $0.tool == .ellipse) && $0.hitTest(source, tolerance: tolerance)
        }) {
            return container
        }
        return document.annotations.reversed().first { $0.tool == .spotlight && $0.hitTest(source, tolerance: tolerance) }
    }

    override func mouseDown(with event: NSEvent) {
        guard busyText == nil else { return }
        finishText()
        activeAlignmentGuides = (nil, nil)
        spacePanLastSource = nil
        window?.makeKey()
        window?.makeFirstResponder(self)
        let p = location(event), source = sourcePoint(p)

        if isWindowPicking {
            if autoDetect {
                let detected = hoverWindow ?? targets?.first { $0.rect.contains(source) }
                drag = .pendingAuto(p, source, detected)
                return
            } else if let target = targets?.first(where: { $0.rect.contains(source) }) {
                onWindow?(target.id)
                return
            }
        }

        if let crop = document.selection, let grip = grip(at: p, in: crop) {
            drag = .resize(grip, crop)
        } else if tool == .select, let selected = selectedAnnotation, let handle = annotationHandle(at: p, for: selected) {
            drag = .annotationHandle(selected.id, handle, selected)
        } else if tool == .select, let hit = hitTestAnnotation(at: source) {
            document.selectedAnnotationID = hit.id
            if event.clickCount == 2 && (hit.tool == .text || hit.tool == .callout) {
                beginEditingExistingText(hit)
                return
            }
            drag = .moveAnnotation(hit.id, source, hit)
        } else if let crop = document.selection, viewRect(crop).contains(p) {
            document.selectedAnnotationID = nil
            switch tool {
            case .select:
                drag = .move(source, crop.origin)
                NSCursor.closedHand.set()
            case .text:
                beginText(at: source, filledStyle: event.modifierFlags.contains(.option))
                return
            case .counter:
                let num = document.nextCounterNumber()
                draft = Annotation(tool: .counter, points: [source], ink: ink, width: strokeWidth / scaleX, counterNumber: num)
                drag = .mark
            case .blur:
                let altShape = event.modifierFlags.contains(.option)
                let chosenShape: RegionShape = altShape ? (blurShape == .roundedRect ? .ellipse : .roundedRect) : blurShape
                draft = Annotation(
                    tool: .blur,
                    points: [source],
                    ink: ink,
                    width: blurStrength / scaleX,
                    filledStyle: true,
                    shape: chosenShape,
                    strength: blurStrength,
                    frostedStyle: blurFrosted
                )
                drag = .mark
            case .spotlight:
                let altShape = event.modifierFlags.contains(.option)
                let chosenShape: RegionShape = altShape ? (spotlightShape == .roundedRect ? .ellipse : .roundedRect) : spotlightShape
                draft = Annotation(
                    tool: .spotlight,
                    points: [source],
                    ink: ink,
                    width: spotlightStrength / scaleX,
                    filledStyle: true,
                    shape: chosenShape,
                    strength: spotlightStrength,
                    softBackdrop: spotlightSoftBackdrop,
                    tintedBorder: spotlightTintActive
                )
                drag = .mark
            default:
                draft = Annotation(tool: tool, points: [source], ink: ink, width: strokeWidth / scaleX, filledStyle: true)
                drag = .mark
            }
        } else if imageRect.contains(p), (document.selection == nil || tool == .select) {
            document.selectedAnnotationID = nil
            drag = .select(source, document.selection)
            document.selection = CGRect(origin: source, size: .zero)
        }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let currentDrag = drag else { return }
        let pView = location(event)
        let p = sourcePoint(pView)
        cursorPoint = imageRect.clampedPoint(pView)
        switch currentDrag {
        case let .pendingAuto(startView, startSource, _):
            guard hypot(pView.x - startView.x, pView.y - startView.y) >= 4 else {
                updateCrosshairAndMagnifier()
                return
            }
            hoverWindow = nil
            targets = nil
            overlayView.updateWindowFocus(rect: nil)
            drag = .select(startSource, nil)
            document.selection = CGRect(between: startSource, and: p).integral.intersection(document.bounds)
            updateCrosshairAndMagnifier()
            positionFloatingUI()
        case let .select(start, previous):
            let spacePressed = spaceKeyDown && (
                NSClassFromString("XCTestCase") != nil
                || CGEventSource.keyState(.hidSystemState, key: 49)
            )
            if spacePressed {
                if let last = spacePanLastSource, var rect = document.selection {
                    let rawDx = p.x - last.x
                    let rawDy = p.y - last.y
                    let clampedX = min(max(document.bounds.minX, rect.minX + rawDx), max(document.bounds.minX, document.bounds.maxX - rect.width))
                    let clampedY = min(max(document.bounds.minY, rect.minY + rawDy), max(document.bounds.minY, document.bounds.maxY - rect.height))
                    let dx = clampedX - rect.minX
                    let dy = clampedY - rect.minY
                    rect.origin = CGPoint(x: clampedX, y: clampedY)
                    document.selection = rect
                    drag = .select(CGPoint(x: start.x + dx, y: start.y + dy), previous)
                }
                spacePanLastSource = p
            } else {
                spacePanLastSource = nil
                document.selection = Self.constrainedSelectionRect(
                    from: start,
                    to: p,
                    shiftHeld: event.modifierFlags.contains(.shift),
                    bounds: document.bounds
                )
            }
            updateCrosshairAndMagnifier()
            positionFloatingUI()
        case let .move(start, origin):
            let currentSize = document.selection?.size ?? .zero
            let snapped = snappedOrigin(
                rawOrigin: CGPoint(x: origin.x + p.x - start.x, y: origin.y + p.y - start.y),
                size: currentSize,
                within: document.bounds,
                disableSnap: event.modifierFlags.contains(.option)
            )
            activeAlignmentGuides = snapped.guides
            document.moveSelection(to: snapped.origin)
            positionFloatingUI()
        case let .resize(grip, box):
            document.selection = Self.constrainedResizeRect(
                box,
                grip: grip,
                to: p,
                shiftHeld: event.modifierFlags.contains(.shift),
                bounds: document.bounds
            )
            updateCrosshairAndMagnifier()
            positionFloatingUI()
        case let .moveAnnotation(id, start, original):
            let rawDx = p.x - start.x
            let rawDy = p.y - start.y
            var dx = rawDx
            var dy = rawDy
            var guideX: CGFloat?
            var guideY: CGFloat?
            if !event.modifierFlags.contains(.option) {
                let container = document.selection ?? document.bounds
                let box = original.boundingBox
                let threshold = max(3, 5 / max(0.25, scaleX))
                if abs((box.midX + rawDx) - container.midX) <= threshold {
                    dx = container.midX - box.midX
                    guideX = container.midX
                }
                if abs((box.midY + rawDy) - container.midY) <= threshold {
                    dy = container.midY - box.midY
                    guideY = container.midY
                }
            }
            activeAlignmentGuides = (guideX, guideY)
            var updated = original
            updated.offsetBy(dx: dx, dy: dy)
            document.replaceAnnotation(id: id, with: updated, recordUndo: false)
        case let .annotationHandle(id, handle, _):
            guard var current = document.annotation(for: id) else { return }
            current.dragHandle(handle, to: p)
            document.replaceAnnotation(id: id, with: current, recordUndo: false)
        case .mark:
            guard let markTool = draft?.tool, let crop = document.selection else { return }
            var end = crop.clampedPoint(p)
            if markTool == .counter {
                draft?.points = [end]
            } else if markTool == .marker, event.modifierFlags.contains(.shift), let start = draft?.points.first {
                let dx = end.x - start.x, dy = end.y - start.y
                let step = CGFloat.pi / 4
                let angle = (atan2(dy, dx) / step).rounded() * step
                let snapped = crop.clampedPoint(.init(x: start.x + hypot(dx, dy) * cos(angle),
                                                      y: start.y + hypot(dx, dy) * sin(angle)))
                draft?.points = [start, snapped]
            } else if markTool == .pen || markTool == .marker {
                guard end != draft?.points.last else { return }
                draft?.points.append(end)
            } else {
                guard let start = draft?.points.first else { return }
                if event.modifierFlags.contains(.shift) {
                    let dx = end.x - start.x, dy = end.y - start.y
                    if [.rectangle, .ellipse, .redact, .blur, .spotlight, .callout].contains(markTool) {
                        let length = min(abs(dx), abs(dy))
                        end = .init(x: start.x + (dx < 0 ? -length : length), y: start.y + (dy < 0 ? -length : length))
                    } else {
                        let step = CGFloat.pi / 4
                        let angle = (atan2(dy, dx) / step).rounded() * step
                        end = crop.clampedPoint(.init(x: start.x + hypot(dx, dy) * cos(angle),
                                                     y: start.y + hypot(dx, dy) * sin(angle)))
                    }
                }
                draft?.points = [start, end]
            }
        }
        overlayView.needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        mouseDragged(with: event)
        guard let finalDrag = drag else { return }
        var quickCopy = false
        switch finalDrag {
        case let .pendingAuto(_, _, target):
            drag = nil
            if let target {
                onWindow?(target.id)
                return
            } else {
                targets = nil
                hoverWindow = nil
                overlayView.updateWindowFocus(rect: nil)
                document.selection = document.bounds
                onSelection?(self)
                quickCopy = event.modifierFlags.contains(.control)
            }
        case let .select(_, previous):
            if let crop = document.selection, crop.width * scaleX >= 2, crop.height * scaleY >= 2 {
                onSelection?(self)
                quickCopy = event.modifierFlags.contains(.control)
            } else {
                document.selection = previous
            }
        case let .moveAnnotation(id, _, original):
            document.commitMutation(id: id, from: original)
        case let .annotationHandle(id, _, original):
            document.commitMutation(id: id, from: original)
        case .mark:
            if let draft {
                if draft.tool == .callout {
                    let box = CGRect(between: draft.points.first ?? .zero, and: draft.points.last ?? .zero)
                    let crop = document.selection ?? document.bounds
                    let minW = min(crop.width, max(96, 150 / scaleX))
                    let minH = min(crop.height, max(36, 44 / scaleX))
                    let w = min(crop.width, max(minW, box.width))
                    let h = min(crop.height, max(minH, box.height))
                    let rawOrigin = (box.width < 8 && box.height < 8) ? (draft.points.first ?? .zero) : box.origin
                    let ox = min(max(crop.minX, rawOrigin.x), max(crop.minX, crop.maxX - w))
                    let oy = min(max(crop.minY, rawOrigin.y), max(crop.minY, crop.maxY - h))
                    let sized = CGRect(x: ox, y: oy, width: w, height: h)
                    let tailOffset = 14 / scaleX
                    let tailY = sized.maxY + tailOffset <= crop.maxY ? sized.maxY + tailOffset : max(crop.minY, sized.minY - tailOffset)
                    let tailX = min(sized.maxX - min(16 / scaleX, sized.width * 0.2), sized.minX + min(20 / scaleX, sized.width * 0.3))
                    let calloutMark = Annotation(
                        tool: .callout,
                        points: [sized.origin, CGPoint(x: sized.maxX, y: sized.maxY)],
                        ink: draft.ink,
                        width: draft.width,
                        controlPoint: CGPoint(x: tailX, y: tailY),
                        filledStyle: true
                    )
                    self.drag = nil
                    self.draft = nil
                    beginCalloutText(calloutMark)
                    return
                } else if Self.shouldCommitAnnotation(draft) {
                    document.append(draft)
                }
            }
        default: break
        }
        drag = nil
        draft = nil
        activeAlignmentGuides = (nil, nil)
        spaceKeyDown = false
        spacePanLastSource = nil
        refresh()
        updatePointer(location(event))
        if quickCopy { perform(.copy) }
    }

}
