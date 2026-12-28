import AppKit
import Carbon.HIToolbox

extension EditorCanvas {
    func handleCommand(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(KeyCombo.modifierMask)
        if textField != nil, let key = event.charactersIgnoringModifiers?.lowercased() {
            if flags == .command && ["a", "c", "x", "v", "z"].contains(key) { return false }
            if flags == [.command, .shift] && key == "z" { return false }
        }
        if let matched = shortcuts.matchingEditorAction(for: event) {
            if matched == .selectAll {
                guard !isWindowPicking || autoDetect else { return false }
                targets = nil
                hoverWindow = nil
                overlayView.updateWindowFocus(rect: nil)
                document.selection = document.bounds
                onSelection?(self)
                refresh()
            } else if matched == .undo {
                undoMark()
            } else if matched == .redo {
                redoMark()
            } else if let action = matched.editorAction {
                if document.selection != nil { perform(action) }
            } else {
                return false
            }
            return true
        }
        if flags == .command, let key = event.charactersIgnoringModifiers?.lowercased(), ["w", "x"].contains(key) {
            perform(.cancel)
            return true
        }
        return false
    }

    override func keyDown(with event: NSEvent) {
        if handleCommand(event) { return }
        if event.keyCode == 53 {
            if tools.isShowingBackdropPopover {
                tools.closePopovers()
                return
            }
            if textField != nil {
                finishText(commit: false)
                return
            }
            if document.selectedAnnotationID != nil {
                document.selectedAnnotationID = nil
                refresh()
                return
            }
            perform(.cancel)
            return
        }
        if busyText != nil { return }
        if (event.keyCode == 51 || event.keyCode == 117), textField == nil, let selectedID = document.selectedAnnotationID {
            document.deleteAnnotation(id: selectedID)
            refresh()
            return
        }
        if event.keyCode == 48, textField == nil, let selected = selectedAnnotation, (selected.tool == .blur || selected.tool == .spotlight) {
            let next: RegionShape = selected.shape == .roundedRect ? .ellipse : .roundedRect
            setRegionShape(next, for: selected.tool)
            return
        }
        if !magnifierView.isHidden && event.keyCode == 8 && event.modifierFlags.intersection(KeyCombo.modifierMask).isEmpty {
            let hex = magnifierView.currentHex
            try? CaptureClipboard.writeText(hex)
            showTransientSizeHUD("Copied \(hex)")
            return
        }
        if event.keyCode == 49 {
            if case .select = drag {
                spaceKeyDown = true
                return
            }
            if autoDetect && document.selection == nil {
                if let target = hoverWindow {
                    onWindow?(target.id)
                } else {
                    targets = nil
                    hoverWindow = nil
                    overlayView.updateWindowFocus(rect: nil)
                    document.selection = document.bounds
                    onSelection?(self)
                    refresh()
                }
                return
            }
        }
        if [36, 76].contains(event.keyCode), textField == nil, document.selection != nil {
            perform(functions.primaryAction.editorAction)
            return
        }
        if let crop = document.selection, (123...126).contains(event.keyCode) {
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let dx: CGFloat = event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0
            let dy: CGFloat = event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0
            document.moveSelection(to: .init(x: crop.minX + dx, y: crop.minY + dy)); refresh(); return
        }
        if let matchedTool = shortcuts.matchingTool(for: event) {
            setTool(matchedTool)
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            spaceKeyDown = false
            spacePanLastSource = nil
        }
        super.keyUp(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(KeyCombo.modifierMask)
        guard mods == .command, busyText == nil, document.selection != nil else {
            scrollDeltaAccumulator = 0
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began || event.phase == .ended || event.phase == .cancelled {
            scrollDeltaAccumulator = 0
        }
        let rawDelta = event.scrollingDeltaY
        guard rawDelta != 0 else { return }
        let directional = event.isDirectionInvertedFromDevice ? -rawDelta : rawDelta
        let stepDelta: CGFloat
        if event.hasPreciseScrollingDeltas {
            scrollDeltaAccumulator += directional
            let threshold: CGFloat = 10
            let steps = Int((scrollDeltaAccumulator / threshold).rounded(.towardZero))
            guard steps != 0 else { return }
            scrollDeltaAccumulator -= CGFloat(steps) * threshold
            stepDelta = CGFloat(steps)
        } else {
            let magnitude = min(2, max(1, Int((abs(directional) / 4).rounded(.down))))
            stepDelta = directional > 0 ? CGFloat(magnitude) : -CGFloat(magnitude)
        }
        let current = effectiveStrength(for: selectedAnnotation?.tool ?? tool)
        setWidth(current + stepDelta, keepTextEditing: true, showHUD: true, coalesce: true)
    }

    override func cancelOperation(_ sender: Any?) { perform(.cancel) }

    static func shouldCommitAnnotation(_ draft: Annotation) -> Bool {
        if draft.tool == .pen || draft.tool == .marker || draft.tool == .counter { return !draft.points.isEmpty }
        guard let start = draft.points.first, let end = draft.points.last, draft.points.count >= 2 else {
            return false
        }
        return hypot(end.x - start.x, end.y - start.y) >= 2
    }
}
