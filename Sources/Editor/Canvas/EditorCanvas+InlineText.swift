import AppKit

extension EditorCanvas {
    func beginText(at p: CGPoint, filledStyle: Bool = false) {
        let mark = Annotation(tool: .text, points: [p], ink: ink, width: strokeWidth / scaleX, filledStyle: filledStyle)
        openInlineField(for: mark, editingID: nil)
    }

    func beginCalloutText(_ mark: Annotation) {
        openInlineField(for: mark, editingID: nil)
    }

    func beginEditingExistingText(_ mark: Annotation) {
        openInlineField(for: mark, editingID: mark.id)
    }

    static func inlineTextBackdrop(filledStyle: Bool, ink: Ink) -> NSColor {
        if filledStyle { return ink.color }
        let isDarkInk = (ink.contrastingTextColor.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) > 0.5
        return isDarkInk ? NSColor.white.withAlphaComponent(0.84) : NSColor.black.withAlphaComponent(0.42)
    }

    func openInlineField(for mark: Annotation, editingID: UUID?) {
        guard let crop = document.selection, let originSource = mark.points.first else { return }
        let origin = viewRect(CGRect(origin: originSource, size: .zero)).origin
        let maxRoom = max(64, imageRect.maxX - origin.x)
        let fontSize = mark.tool == .callout ? mark.calloutBaseFontSize * scaleX : mark.fontSize * scaleX
        let useFilled = mark.tool == .callout || mark.filledStyle
        let field = NSTextField(frame: CGRect(x: origin.x, y: origin.y, width: 100, height: 28))
        field.font = .systemFont(ofSize: fontSize, weight: .semibold)
        field.isBordered = false
        field.backgroundColor = Self.inlineTextBackdrop(filledStyle: useFilled, ink: mark.ink)
        field.drawsBackground = true
        field.textColor = useFilled ? mark.ink.contrastingTextColor : mark.ink.color
        field.focusRingType = .none
        field.placeholderString = mark.tool == .callout ? "Callout" : "Text"
        field.stringValue = mark.text
        field.usesSingleLineMode = false
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.delegate = self
        field.setAccessibilityLabel("Annotation text")
        addSubview(field)
        textField = field
        textMark = mark
        editingAnnotationID = editingID
        if mark.tool == .callout {
            syncCalloutFieldLayout(field: field, text: mark.text)
        } else {
            let lineCount = max(1, mark.text.components(separatedBy: "\n").count)
            field.frame = CGRect(
                x: origin.x - 3,
                y: origin.y - 2,
                width: max(84, min(maxRoom, viewRect(crop).maxX - origin.x + 3)),
                height: max(24, fontSize * 1.35 * CGFloat(lineCount) + 6)
            )
            syncPlainTextFieldLayout(field: field, text: mark.text)
        }
        overlayView.needsDisplay = true
        window?.makeFirstResponder(field)
    }

    func syncCalloutFieldLayout(field: NSTextField, text: String) {
        guard let crop = document.selection, var mark = textMark else { return }
        let baseBubble = mark.calloutBubbleBox
        mark.points = [baseBubble.origin, CGPoint(x: baseBubble.maxX, y: baseBubble.maxY)]

        let fontSize = mark.calloutBaseFontSize * scaleX
        field.font = .systemFont(ofSize: fontSize, weight: .semibold)

        let effectiveText = text
        var measured = Annotation.requiredCalloutTextHeight(
            for: effectiveText,
            bubbleWidth: baseBubble.width,
            desiredFontSize: mark.calloutBaseFontSize
        )
        var padX = measured.padX * scaleX
        var bubble = viewRect(baseBubble)
        var fieldW = max(48, bubble.width - max(6, (padX - 2) * 2))

        var editorUsedHeight: CGFloat = 0
        if let tv = field.currentEditor() as? NSTextView,
           let lm = tv.layoutManager,
           let tc = tv.textContainer {
            tv.frame.size.width = fieldW
            tc.lineFragmentPadding = 2
            tc.containerSize = NSSize(width: max(20, fieldW), height: 10_000)
            lm.ensureLayout(for: tc)
            editorUsedHeight = ceil(lm.usedRect(for: tc).height)
        }

        let neededSourceHeight: CGFloat
        if editorUsedHeight > 0 {
            let extraSourceH = editorUsedHeight / max(0.0001, scaleX)
            neededSourceHeight = max(measured.textHeight, extraSourceH)
        } else {
            neededSourceHeight = measured.textHeight
        }

        if neededSourceHeight > measured.textHeight {
            let targetH = min(crop.height, max(baseBubble.height, ceil(neededSourceHeight + measured.padY * 2)))
            let maxOriginY = max(crop.minY, crop.maxY - targetH)
            let nextY = min(baseBubble.minY, maxOriginY)
            let expandedRect = CGRect(x: baseBubble.minX, y: nextY, width: baseBubble.width, height: targetH)
            mark.points = [expandedRect.origin, CGPoint(x: expandedRect.maxX, y: expandedRect.maxY)]
            if var tip = mark.controlPoint {
                if tip.y > baseBubble.maxY, expandedRect.maxY > baseBubble.maxY {
                    tip.y = min(crop.maxY, tip.y + (expandedRect.maxY - baseBubble.maxY))
                } else if tip.y < baseBubble.minY, expandedRect.minY < baseBubble.minY {
                    tip.y = max(crop.minY, tip.y - (baseBubble.minY - expandedRect.minY))
                }
                mark.controlPoint = tip
            }
        } else {
            let expanded = Annotation.expandedCalloutGeometry(for: effectiveText, mark: mark, within: crop)
            mark.points = expanded.points
            mark.controlPoint = expanded.controlPoint
        }
        textMark = mark

        bubble = viewRect(mark.calloutBubbleBox)
        measured = Annotation.requiredCalloutTextHeight(
            for: effectiveText,
            bubbleWidth: mark.calloutBubbleBox.width,
            desiredFontSize: mark.calloutBaseFontSize
        )
        padX = measured.padX * scaleX
        fieldW = max(48, bubble.width - max(6, (padX - 2) * 2))
        let textH = max(measured.textHeight * scaleX, editorUsedHeight)
        let fieldX = bubble.minX + max(3, padX - 2)
        let fieldH = max(fontSize * 1.35 + 4, min(max(24, bubble.height - 4), textH + 6))
        let fieldY = bubble.minY + max(2, (bubble.height - fieldH) / 2)
        field.frame = CGRect(x: fieldX, y: fieldY, width: fieldW, height: fieldH)
        if let tv = field.currentEditor() as? NSTextView {
            tv.frame.size.width = field.bounds.width
            (tv.superview as? NSClipView)?.scroll(to: .zero)
        }
        _ = effectiveText
    }

    func syncPlainTextFieldLayout(field: NSTextField, text: String) {
        guard let crop = document.selection, let originSource = textMark?.points.first else { return }
        let origin = viewRect(CGRect(origin: originSource, size: .zero)).origin
        let fontSize = field.font?.pointSize ?? ((textMark?.fontSize ?? 16) * scaleX)
        let font = field.font ?? NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let maxRoom = max(84, min(imageRect.maxX - origin.x, viewRect(crop).maxX - origin.x + 3))
        let measured = ((text.isEmpty ? "Text" : text) as NSString).boundingRect(
            with: NSSize(width: max(40, maxRoom - 6), height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let lineH = max(fontSize * 1.35, ceil(font.ascender - font.descender + 4))
        field.frame = CGRect(
            x: origin.x - 3,
            y: origin.y - 2,
            width: maxRoom,
            height: max(24, ceil(measured.height) + 8, lineH + 6)
        )
    }

    func finishText(commit: Bool = true) {
        guard let field = textField else { return }
        let value = field.currentEditor()?.string ?? field.stringValue
        let existingID = editingAnnotationID
        textField = nil
        editingAnnotationID = nil
        field.delegate = nil
        if commit, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, var mark = textMark {
            mark.text = value
            if mark.tool == .text, let crop = document.selection, let originSource = mark.points.first {
                let origin = viewRect(CGRect(origin: originSource, size: .zero)).origin
                let maxRoom = max(84, min(imageRect.maxX - origin.x, viewRect(crop).maxX - origin.x + 3))
                mark.textMaxWidth = max(40, (maxRoom - 6) / max(0.0001, scaleX))
            } else if mark.tool == .callout, let crop = document.selection {
                let baseBubble = mark.calloutBubbleBox
                mark.points = [baseBubble.origin, CGPoint(x: baseBubble.maxX, y: baseBubble.maxY)]
                let expanded = Annotation.expandedCalloutGeometry(for: value, mark: mark, within: crop)
                mark.points = expanded.points
                mark.controlPoint = expanded.controlPoint
            }
            if let existingID {
                document.replaceAnnotation(id: existingID, with: mark)
            } else {
                document.append(mark)
            }
        }
        textMark = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        refresh()
    }
    func controlTextDidChange(_ obj: Notification) {
        guard let field = textField, let mark = textMark else { return }
        let value = field.currentEditor()?.string ?? field.stringValue
        if mark.tool == .callout {
            syncCalloutFieldLayout(field: field, text: value)
            overlayView.needsDisplay = true
        } else {
            syncPlainTextFieldLayout(field: field, text: value)
        }
    }
    func controlTextDidEndEditing(_ obj: Notification) { finishText() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { finishText(commit: false); return true }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                if let field = textField, let mark = textMark {
                    if mark.tool == .callout {
                        syncCalloutFieldLayout(field: field, text: textView.string)
                        overlayView.needsDisplay = true
                    } else {
                        syncPlainTextFieldLayout(field: field, text: textView.string)
                    }
                }
                return true
            }
            finishText()
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)), var mark = textMark, mark.tool == .text {
            mark.filledStyle.toggle()
            textMark = mark
            textField?.backgroundColor = Self.inlineTextBackdrop(filledStyle: mark.filledStyle, ink: mark.ink)
            textField?.textColor = mark.filledStyle ? mark.ink.contrastingTextColor : mark.ink.color
            return true
        }
        return false
    }

}
