import AppKit

extension EditorCanvas {
    var isDraggingSelectionOrMark: Bool {
        guard let drag else { return false }
        if case .pendingAuto = drag { return false }
        return true
    }

    static func overlayMaskAlpha(hasSelection: Bool, hasHoverWindow: Bool) -> CGFloat {
        hasSelection ? SelectionFrameStyle.selectedMaskAlpha : (hasHoverWindow ? SelectionFrameStyle.hoverMaskAlpha : SelectionFrameStyle.idleMaskAlpha)
    }

    func drawOverlay(in ctx: CGContext) {
        let image = imageRect
        let crop = document.selection ?? hoverWindow?.rect
        var clipCornerRadius: CGFloat = 0

        if document.backdrop.enabled, let crop, document.selection != nil {
            let rect = viewRect(crop)
            let rawFrameRect = viewRect(frameSourceRect(for: crop))
            let frameRect = rawFrameRect.intersection(bounds)
            clipCornerRadius = min(
                document.backdrop.cornerRadius * max(1, document.logicalScale),
                min(crop.width, crop.height) / 2
            ) * scaleX
            let cardPath = CGPath(roundedRect: rect, cornerWidth: clipCornerRadius, cornerHeight: clipCornerRadius, transform: nil)

            let maskAlpha = Self.overlayMaskAlpha(hasSelection: true, hasHoverWindow: false)
            ctx.saveGState()
            ctx.setFillColor(NSColor.black.withAlphaComponent(image != bounds ? 0.78 : maskAlpha).cgColor)
            ctx.beginPath()
            ctx.addRect(image != bounds ? bounds : image)
            if !frameRect.isNull {
                ctx.addRect(frameRect)
            }
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()

            if !frameRect.isNull {
                ctx.saveGState()
                ctx.beginPath()
                ctx.addRect(frameRect)
                ctx.addPath(cardPath)
                ctx.clip(using: .evenOdd)
                ctx.saveGState()
                ctx.translateBy(x: rawFrameRect.minX, y: rawFrameRect.minY)
                document.backdrop.drawBackground(in: ctx, size: rawFrameRect.size, flipped: true)
                ctx.restoreGState()

                if document.backdrop.shadow > 0.01 {
                    let shadowScale = max(1, document.logicalScale) * scaleX
                    ctx.saveGState()
                    ctx.setShadow(
                        offset: CGSize(width: 0, height: -12 * shadowScale),
                        blur: 28 * document.backdrop.shadow * shadowScale,
                        color: NSColor.black.withAlphaComponent(0.42 * document.backdrop.shadow).cgColor
                    )
                    ctx.addPath(cardPath)
                    ctx.setFillColor(NSColor.black.cgColor)
                    ctx.fillPath()
                    ctx.restoreGState()
                }
                ctx.restoreGState()

                if clipCornerRadius > 0.5 || document.backdrop.isLightBackground {
                    ctx.saveGState()
                    let rim = document.backdrop.isLightBackground
                        ? NSColor.black.withAlphaComponent(0.10).cgColor
                        : NSColor.white.withAlphaComponent(0.18).cgColor
                    ctx.setStrokeColor(rim)
                    ctx.setLineWidth(max(1, max(1, document.logicalScale) * scaleX))
                    ctx.addPath(cardPath)
                    ctx.strokePath()
                    ctx.restoreGState()
                }

                ctx.saveGState()
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
                ctx.setLineWidth(0.75)
                ctx.stroke(frameRect.insetBy(dx: 0.5, dy: 0.5))
                ctx.restoreGState()
            }
        } else {
            let maskAlpha = Self.overlayMaskAlpha(hasSelection: document.selection != nil, hasHoverWindow: hoverWindow != nil)
            ctx.setFillColor(NSColor.black.withAlphaComponent(maskAlpha).cgColor)
            if let crop {
                let rect = viewRect(crop).intersection(image)
                if !rect.isNull {
                    ctx.beginPath()
                    ctx.addRect(image)
                    ctx.addRect(rect)
                    ctx.fillPath(using: .evenOdd)
                } else {
                    ctx.fill(image)
                }
            } else {
                ctx.fill(image)
            }
        }

        if let crop {
            let rect = viewRect(crop)
            let combineWithDraft = draft != nil && (
                draft?.tool == .spotlight ||
                ((draft?.tool == .blur || draft?.tool == .redact) && document.annotations.contains(where: { $0.tool == .spotlight }))
            )
            if combineWithDraft {
                let visible = editingAnnotationID == nil
                    ? document.annotations
                    : document.annotations.filter { $0.id != editingAnnotationID }
                ctx.saveGState()
                if clipCornerRadius > 0.5 {
                    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: clipCornerRadius, cornerHeight: clipCornerRadius, transform: nil))
                    ctx.clip()
                } else {
                    ctx.clip(to: rect)
                }
                ctx.translateBy(x: image.minX, y: image.minY)
                ctx.scaleBy(x: scaleX, y: scaleY)
                Annotation.drawSet(visible, draft: draft, in: ctx, clipBox: crop, source: document.source, sourceID: document.sourceID, useCache: false)
                ctx.restoreGState()
            } else {
                if !document.annotations.isEmpty {
                    overlayView.drawCommittedMarks(
                        in: ctx,
                        crop: crop,
                        viewRect: rect,
                        imageRect: image,
                        scaleX: scaleX,
                        scaleY: scaleY,
                        cornerRadius: clipCornerRadius,
                        hiddenID: editingAnnotationID,
                        document: document
                    )
                } else {
                    overlayView.clearCommittedMarksCache()
                }

                if let draft {
                    ctx.saveGState()
                    if clipCornerRadius > 0.5 {
                        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: clipCornerRadius, cornerHeight: clipCornerRadius, transform: nil))
                        ctx.clip()
                    } else {
                        ctx.clip(to: rect)
                    }
                    ctx.translateBy(x: image.minX, y: image.minY)
                    ctx.scaleBy(x: scaleX, y: scaleY)
                    // Reuse the source blur as the draft rectangle moves. Only the
                    // preview crop changes, and export still renders the full-quality patch.
                    draft.draw(in: ctx, source: document.source, sourceID: document.sourceID, useCache: false)
                    ctx.restoreGState()
                }
            }

            if let draft, (draft.tool == .blur || draft.tool == .redact) {
                let draftView = viewRect(draft.boundingBox)
                if draftView.width >= 2, draftView.height >= 2 {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
                    ctx.setLineWidth(1)
                    ctx.setLineDash(phase: 0, lengths: [4, 3])
                    if draft.tool == .blur && draft.shape == .ellipse {
                        ctx.strokeEllipse(in: draftView)
                    } else {
                        ctx.stroke(draftView)
                    }
                    ctx.restoreGState()
                }
            }

            if textField != nil, var liveBubble = textMark, liveBubble.tool == .callout {
                liveBubble.text = ""
                ctx.saveGState()
                if clipCornerRadius > 0.5 {
                    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: clipCornerRadius, cornerHeight: clipCornerRadius, transform: nil))
                    ctx.clip()
                } else {
                    ctx.clip(to: rect)
                }
                ctx.translateBy(x: image.minX, y: image.minY)
                ctx.scaleBy(x: scaleX, y: scaleY)
                liveBubble.draw(in: ctx, source: document.source, useCache: false)
                ctx.restoreGState()
            }

            if let selected = selectedAnnotation, tool == .select, drag == nil {
                drawAnnotationHandles(for: selected, in: ctx, clipRect: rect)
            }

            if document.selection != nil {
                if presentation == .display, functions.showCrosshair, isSelectingOrResizing || isMovingSelection,
                   rect.width >= 2 || rect.height >= 2 {
                    drawEdgeExtensionGuides(around: rect, in: image, ctx: ctx)
                }

                let outline = rect.insetBy(dx: 0.5, dy: 0.5)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(SelectionFrameStyle.outerStrokeAlpha).cgColor)
                ctx.setLineWidth(SelectionFrameStyle.outerStrokeWidth)
                ctx.stroke(outline)
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(SelectionFrameStyle.innerStrokeAlpha).cgColor)
                ctx.setLineWidth(SelectionFrameStyle.innerStrokeWidth)
                ctx.stroke(outline)

                let showCornerGrips = drag == nil || (rect.width >= 8 && rect.height >= 8)
                if showCornerGrips {
                    let grips: [Grip] = drag == nil ? Grip.allCases : [.topLeft, .topRight, .bottomLeft, .bottomRight]
                    let d = SelectionFrameStyle.cornerHandleDiameter
                    let r = d / 2
                    for grip in grips {
                        let p = grip.point(in: rect)
                        let handle = CGRect(x: p.x - r, y: p.y - r, width: d, height: d)
                        ctx.setFillColor(NSColor.white.cgColor)
                        ctx.fillEllipse(in: handle)
                        ctx.setStrokeColor(NSColor.black.withAlphaComponent(SelectionFrameStyle.cornerHandleStrokeAlpha).cgColor)
                        ctx.setLineWidth(SelectionFrameStyle.cornerHandleStrokeWidth)
                        ctx.strokeEllipse(in: handle)
                    }
                }
            }

            if activeAlignmentGuides.x != nil || activeAlignmentGuides.y != nil {
                let guideScope: CGRect = isMovingSelection ? image : (document.selection != nil ? rect : image)
                drawCenterSnapGuides(in: guideScope, image: image, ctx: ctx)
            }
        }
    }

    func drawEdgeExtensionGuides(around rect: CGRect, in image: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: image)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [3, 3])
        for x in [rect.minX, rect.maxX] {
            let px = floor(x) + 0.5
            if px > image.minX && px < image.maxX {
                ctx.move(to: CGPoint(x: px, y: image.minY))
                ctx.addLine(to: CGPoint(x: px, y: image.maxY))
            }
        }
        for y in [rect.minY, rect.maxY] {
            let py = floor(y) + 0.5
            if py > image.minY && py < image.maxY {
                ctx.move(to: CGPoint(x: image.minX, y: py))
                ctx.addLine(to: CGPoint(x: image.maxX, y: py))
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    func drawCenterSnapGuides(in scope: CGRect, image: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: scope)
        let lines: [(CGPoint, CGPoint)] = [
            activeAlignmentGuides.x.map { gx in
                let vx = floor(image.minX + gx * scaleX) + 0.5
                return (CGPoint(x: vx, y: scope.minY), CGPoint(x: vx, y: scope.maxY))
            },
            activeAlignmentGuides.y.map { gy in
                let vy = floor(image.minY + gy * scaleY) + 0.5
                return (CGPoint(x: scope.minX, y: vy), CGPoint(x: scope.maxX, y: vy))
            }
        ].compactMap { $0 }

        guard !lines.isEmpty else {
            ctx.restoreGState()
            return
        }

        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(2.5)
        for (a, b) in lines {
            ctx.move(to: a)
            ctx.addLine(to: b)
        }
        ctx.strokePath()

        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        for (a, b) in lines {
            ctx.move(to: a)
            ctx.addLine(to: b)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    func drawAnnotationHandles(for mark: Annotation, in ctx: CGContext, clipRect: CGRect) {
        let box = viewRect(mark.boundingBox)
        ctx.saveGState()
        ctx.clip(to: clipRect.insetBy(dx: -8, dy: -8))
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(box.insetBy(dx: -3, dy: -3))
        ctx.setLineDash(phase: 0, lengths: [])

        for (handle, sourcePt) in mark.handles() {
            let pt = CGPoint(x: imageRect.minX + sourcePt.x * scaleX, y: imageRect.minY + sourcePt.y * scaleY)
            let rect = CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)
            if case .controlPoint = handle {
                ctx.setFillColor(NSColor.controlAccentColor.cgColor)
            } else {
                ctx.setFillColor(NSColor.white.cgColor)
            }
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.strokeEllipse(in: rect)
        }
        ctx.restoreGState()
    }

}
