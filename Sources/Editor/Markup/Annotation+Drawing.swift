import AppKit
import CoreText

extension Annotation {
    static func drawSet(_ marks: [Annotation], draft: Annotation? = nil, in context: CGContext,
                        clipBox: CGRect, source: CGImage?, sourceID: UUID? = nil, useCache: Bool = true) {
        var spotlights: [Annotation] = []
        var privacyMarks: [Annotation] = []
        var overlayMarks: [Annotation] = []
        for mark in marks {
            switch mark.tool {
            case .spotlight:
                let box = mark.boundingBox
                if box.width >= 2, box.height >= 2 { spotlights.append(mark) }
            case .redact, .blur:
                privacyMarks.append(mark)
            default:
                overlayMarks.append(mark)
            }
        }
        if let draft {
            switch draft.tool {
            case .spotlight:
                let box = draft.boundingBox
                if box.width >= 2, box.height >= 2 { spotlights.append(draft) }
            case .redact, .blur:
                privacyMarks.append(draft)
            default:
                overlayMarks.append(draft)
            }
        }

        for mark in privacyMarks {
            mark.draw(in: context, source: source, sourceID: sourceID, useCache: useCache)
        }

        if !spotlights.isEmpty {
            let effectiveStrength = spotlights.map { $0.strength ?? $0.width }.max() ?? 4
            let dimAlpha = spotlightDimAlpha(for: effectiveStrength)
            let spotPaths = spotlights.map { mark -> (mark: Annotation, path: CGPath) in
                let box = mark.boundingBox
                let cr = max(10, min(clipBox.width, clipBox.height) * 0.015, mark.width * 2.2)
                return (mark, regionPath(in: box, shape: mark.shape, cornerRadius: cr))
            }

            // Optional soft defocus outside spotlights while preserving privacy marks intact.
            if spotlights.contains(where: { $0.softBackdrop }), let source {
                let sourceBounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
                let sampleClip = clipBox.intersection(sourceBounds)
                let defocusRadius = max(2.2, min(9.0, effectiveStrength * 0.55 * max(1, clipBox.width / 800)))
                if !sampleClip.isNull, sampleClip.width >= 1, sampleClip.height >= 1,
                   let blurredFull = blurredSourceImage(source: source, sourceID: sourceID, radius: defocusRadius, maxDimension: 1200) {
                    let sw = CGFloat(source.width), sh = CGFloat(source.height)
                    let bw = CGFloat(blurredFull.width), bh = CGFloat(blurredFull.height)
                    let sx = bw / max(1, sw), sy = bh / max(1, sh)
                    let cropRect = CGRect(
                        x: sampleClip.minX * sx,
                        y: sampleClip.minY * sy,
                        width: max(1, sampleClip.width * sx),
                        height: max(1, sampleClip.height * sy)
                    ).integral.intersection(CGRect(x: 0, y: 0, width: bw, height: bh))
                    if !cropRect.isNull, let patch = blurredFull.cropping(to: cropRect) {
                        context.saveGState()
                        context.beginTransparencyLayer(auxiliaryInfo: nil)
                        context.saveGState()
                        context.translateBy(x: sampleClip.minX, y: sampleClip.maxY)
                        context.scaleBy(x: 1, y: -1)
                        context.interpolationQuality = .high
                        context.draw(patch, in: CGRect(origin: .zero, size: sampleClip.size))
                        context.restoreGState()

                        context.setBlendMode(.clear)
                        for entry in spotPaths {
                            context.addPath(entry.path)
                            context.fillPath()
                        }
                        for pMark in privacyMarks {
                            let pBox = pMark.boundingBox
                            if pMark.tool == .blur {
                                let pRadius = max(4.0, (pMark.strength ?? pMark.width) * 2.8)
                                let pCr = min(min(pBox.width, pBox.height) / 2, max(6, pRadius * 0.55))
                                context.addPath(regionPath(in: pBox, shape: pMark.shape, cornerRadius: pCr))
                                context.fillPath()
                            } else {
                                context.fill(pBox)
                            }
                        }
                        context.endTransparencyLayer()
                        context.restoreGState()
                    }
                }
            }

            // Darken surroundings cleanly using transparency punch-outs so overlapping spotlights merge.
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setFillColor(NSColor.black.withAlphaComponent(dimAlpha).cgColor)
            context.fill(clipBox)
            context.setBlendMode(.clear)
            for entry in spotPaths {
                context.addPath(entry.path)
                context.fillPath()
            }
            context.endTransparencyLayer()
            context.restoreGState()

            // Outer glow + luminous rim clipped outside the merged spotlight interior.
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            for entry in spotPaths {
                let lineW = max(1.25, min(3.5, entry.mark.width * 0.45))
                let rimColor = entry.mark.tintedBorder
                    ? entry.mark.ink.color.withAlphaComponent(0.86)
                    : NSColor.white.withAlphaComponent(0.72)
                let glowColor = entry.mark.tintedBorder
                    ? entry.mark.ink.color.withAlphaComponent(0.45)
                    : NSColor.white.withAlphaComponent(0.28)
                context.saveGState()
                context.setShadow(offset: .zero, blur: max(6, lineW * 5), color: glowColor.cgColor)
                context.setStrokeColor(rimColor.cgColor)
                context.setLineWidth(lineW)
                context.addPath(entry.path)
                context.strokePath()
                context.restoreGState()
            }
            context.setBlendMode(.clear)
            for entry in spotPaths {
                context.addPath(entry.path)
                context.fillPath()
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }

        for mark in overlayMarks {
            mark.draw(in: context, source: source, sourceID: sourceID, useCache: useCache)
        }
    }

    func draw(in context: CGContext, source: CGImage? = nil, sourceID: UUID? = nil, useCache: Bool = true) {
        guard let start = points.first, let end = points.last else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let color = ink.color.cgColor
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let box = CGRect(between: start, and: end)

        switch tool {
        case .select, .spotlight: break
        case .pen, .marker:
            let diameter = tool == .marker ? width * 5 : width
            context.setLineWidth(diameter)
            if tool == .marker { context.setAlpha(0.36) }
            if points.count == 1 {
                context.fillEllipse(in: CGRect(x: start.x - diameter / 2, y: start.y - diameter / 2,
                                               width: diameter, height: diameter))
            } else if points.count == 2 {
                context.move(to: start)
                context.addLine(to: points[1])
                context.strokePath()
            } else {
                // Midpoint quadratic smoothing eliminates polygonal jaggedness in freehand strokes.
                context.beginPath()
                context.move(to: start)
                for i in 1..<(points.count - 1) {
                    let current = points[i]
                    let next = points[i + 1]
                    let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
                    context.addQuadCurve(to: mid, control: current)
                }
                context.addLine(to: points[points.count - 1])
                context.strokePath()
            }
        case .line:
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
        case .arrow:
            let head = min(hypot(end.x - start.x, end.y - start.y) * 0.52, max(10, width * 4.3))
            context.move(to: start)
            let tangentOrigin: CGPoint
            if let cp = controlPoint {
                context.addQuadCurve(to: end, control: cp)
                tangentOrigin = hypot(end.x - cp.x, end.y - cp.y) > 2 ? cp : start
            } else {
                context.addLine(to: end)
                tangentOrigin = start
            }
            let angle = atan2(end.y - tangentOrigin.y, end.x - tangentOrigin.x)
            context.move(to: CGPoint(x: end.x - head * cos(angle - .pi / 5.5), y: end.y - head * sin(angle - .pi / 5.5)))
            context.addLine(to: end)
            context.addLine(to: CGPoint(x: end.x - head * cos(angle + .pi / 5.5), y: end.y - head * sin(angle + .pi / 5.5)))
            context.strokePath()
        case .rectangle:
            context.stroke(box)
        case .ellipse:
            context.strokeEllipse(in: box)
        case .redact:
            drawMosaic(in: context, box: box, source: source, sourceID: sourceID, useCache: useCache)
        case .blur:
            drawBlur(in: context, box: box, source: source, sourceID: sourceID, useCache: useCache)
        case .counter:
            let r = counterRadius
            let circle = CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
            context.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: NSColor.black.withAlphaComponent(0.30).cgColor)
            context.setFillColor(color)
            context.fillEllipse(in: circle)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.setStrokeColor(ink.contrastingTextColor.withAlphaComponent(0.28).cgColor)
            context.setLineWidth(1.25)
            context.strokeEllipse(in: circle.insetBy(dx: 0.6, dy: 0.6))

            let labelFont = NSFont.systemFont(ofSize: max(11, r * 1.05), weight: .bold)
            let attr = NSAttributedString(string: "\(counterNumber)", attributes: [
                .font: labelFont, .foregroundColor: ink.contrastingTextColor
            ])
            let line = CTLineCreateWithAttributedString(attr)
            let bounds = CTLineGetBoundsWithOptions(line, [])
            context.saveGState()
            context.translateBy(x: start.x - bounds.width / 2 - bounds.minX,
                                y: start.y + (labelFont.ascender + labelFont.descender) / 2)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        case .text:
            drawText(in: context, origin: start)
        case .callout:
            drawCallout(in: context)
        }
    }

    func drawText(in context: CGContext, origin: CGPoint) {
        let textColor = filledStyle ? ink.contrastingTextColor : ink.color
        let m = textMetrics(sample: text, color: textColor)

        if filledStyle {
            let pill = textBoundingBox(at: origin)
            let path = CGPath(roundedRect: pill, cornerWidth: 6, cornerHeight: 6, transform: nil)
            context.setFillColor(ink.color.cgColor)
            context.addPath(path)
            context.fillPath()
        }

        for (index, line) in m.lines.enumerated() {
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y + m.font.ascender + CGFloat(index) * m.lineHeight)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    struct CalloutLayout {
        let font: NSFont
        let lines: [CTLine]
        let lineHeight: CGFloat
        let padX: CGFloat
        let padY: CGFloat
        let startY: CGFloat
        let totalHeight: CGFloat
    }

    static func wrappedCTLines(
        text: String,
        font: NSFont,
        color: NSColor,
        maxWidth: CGFloat?
    ) -> [CTLine] {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        var lines: [CTLine] = []
        for paragraph in text.components(separatedBy: "\n") {
            if paragraph.isEmpty {
                lines.append(CTLineCreateWithAttributedString(NSAttributedString(string: "", attributes: attrs)))
                continue
            }
            let attr = NSAttributedString(string: paragraph, attributes: attrs)
            if let maxWidth {
                let typesetter = CTTypesetterCreateWithAttributedString(attr)
                let total = attr.length
                var start = 0
                while start < total {
                    let suggested = CTTypesetterSuggestLineBreak(typesetter, start, Double(maxWidth))
                    let count = max(1, min(suggested, total - start))
                    let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                    lines.append(line)
                    start += count
                }
            } else {
                lines.append(CTLineCreateWithAttributedString(attr))
            }
        }
        return lines
    }

    static func buildCalloutLayout(
        text: String,
        in box: CGRect,
        desiredFontSize: CGFloat,
        color: NSColor,
        allowShrink: Bool
    ) -> CalloutLayout {
        let padX = max(8, min(28, box.width * 0.08))
        let innerWidth = max(16, box.width - padX * 2)

        func measure(fontSize size: CGFloat) -> CalloutLayout {
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let lineHeight = ceil(font.ascender - font.descender + max(2, font.leading))
            let padY = max(5, min(18, size * 0.34))
            let lines = wrappedCTLines(text: text, font: font, color: color, maxWidth: innerWidth)
            let totalHeight = max(lineHeight, CGFloat(max(1, lines.count)) * lineHeight)
            let innerHeight = max(12, box.height - padY * 2)
            let startY: CGFloat = totalHeight <= innerHeight + 0.5
                ? box.minY + (box.height - totalHeight) / 2
                : box.minY + min(padY, max(2, box.height * 0.08))
            return CalloutLayout(
                font: font,
                lines: lines,
                lineHeight: lineHeight,
                padX: padX,
                padY: padY,
                startY: startY,
                totalHeight: totalHeight
            )
        }

        let initial = measure(fontSize: desiredFontSize)
        let minFont = max(6, min(10, desiredFontSize * 0.45))
        if !allowShrink || initial.totalHeight <= max(12, box.height - initial.padY * 2) + 0.5 || desiredFontSize <= minFont {
            return initial
        }

        var lo = minFont
        var hi = desiredFontSize
        var best = measure(fontSize: lo)
        for _ in 0..<8 {
            let mid = (lo + hi) / 2
            let candidate = measure(fontSize: mid)
            if candidate.totalHeight <= max(12, box.height - candidate.padY * 2) + 0.5 {
                best = candidate
                lo = mid
            } else {
                hi = mid
            }
        }
        return best
    }

    static func requiredCalloutTextHeight(
        for text: String,
        bubbleWidth: CGFloat,
        desiredFontSize: CGFloat
    ) -> (textHeight: CGFloat, padX: CGFloat, padY: CGFloat) {
        let probe = CGRect(x: 0, y: 0, width: max(96, bubbleWidth), height: 10_000)
        let content = text.isEmpty ? " " : text
        let layout = buildCalloutLayout(text: content, in: probe, desiredFontSize: desiredFontSize, color: .white, allowShrink: false)
        return (layout.totalHeight, layout.padX, layout.padY)
    }

    static func expandedCalloutGeometry(
        for text: String,
        mark: Annotation,
        within bounds: CGRect
    ) -> (points: [CGPoint], controlPoint: CGPoint?) {
        let box = mark.calloutBubbleBox
        let measured = requiredCalloutTextHeight(for: text, bubbleWidth: box.width, desiredFontSize: mark.calloutBaseFontSize)
        let neededH = ceil(measured.textHeight + measured.padY * 2)
        guard neededH > box.height else {
            return ([box.origin, CGPoint(x: box.maxX, y: box.maxY)], mark.controlPoint)
        }
        let targetH = min(neededH, max(box.height, bounds.height))
        let maxOriginY = max(bounds.minY, bounds.maxY - targetH)
        let nextY = min(box.minY, maxOriginY)
        let newBox = CGRect(x: box.minX, y: nextY, width: box.width, height: targetH)
        var nextTip = mark.controlPoint
        if var tip = nextTip {
            if tip.y > box.maxY, newBox.maxY > box.maxY {
                tip.y = min(bounds.maxY, tip.y + (newBox.maxY - box.maxY))
            } else if tip.y < box.minY, newBox.minY < box.minY {
                tip.y = max(bounds.minY, tip.y - (box.minY - newBox.minY))
            }
            nextTip = tip
        }
        return ([newBox.origin, CGPoint(x: newBox.maxX, y: newBox.maxY)], nextTip)
    }

    func drawCallout(in context: CGContext) {
        let box = calloutBox
        let tip = controlPoint ?? CGPoint(x: box.minX + 20, y: box.maxY + 14)
        let r: CGFloat = min(max(10, min(box.width, box.height) * 0.22), min(box.width, box.height) / 3)
        let tailHalf: CGFloat = max(7, min(14, min(box.width, box.height) * 0.16))
        let loX = box.minX + r + tailHalf + 2
        let hiX = max(loX, box.maxX - r - tailHalf - 2)
        let loY = box.minY + r + tailHalf + 2
        let hiY = max(loY, box.maxY - r - tailHalf - 2)
        let clampedX = max(loX, min(hiX, tip.x))
        let clampedY = max(loY, min(hiY, tip.y))

        enum Edge { case none, bottom, top, left, right }
        let edge: Edge
        if box.contains(tip) {
            edge = .none
        } else if tip.y > box.maxY {
            edge = .bottom
        } else if tip.y < box.minY {
            edge = .top
        } else if tip.x < box.minX {
            edge = .left
        } else {
            edge = .right
        }

        let path = CGMutablePath()
        path.move(to: CGPoint(x: box.minX + r, y: box.minY))
        if edge == .top {
            path.addLine(to: CGPoint(x: clampedX - tailHalf, y: box.minY))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: clampedX + tailHalf, y: box.minY))
        }
        path.addLine(to: CGPoint(x: box.maxX - r, y: box.minY))
        path.addQuadCurve(to: CGPoint(x: box.maxX, y: box.minY + r), control: CGPoint(x: box.maxX, y: box.minY))
        if edge == .right {
            path.addLine(to: CGPoint(x: box.maxX, y: clampedY - tailHalf))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: box.maxX, y: clampedY + tailHalf))
        }
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - r))
        path.addQuadCurve(to: CGPoint(x: box.maxX - r, y: box.maxY), control: CGPoint(x: box.maxX, y: box.maxY))
        if edge == .bottom {
            path.addLine(to: CGPoint(x: clampedX + tailHalf, y: box.maxY))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: clampedX - tailHalf, y: box.maxY))
        }
        path.addLine(to: CGPoint(x: box.minX + r, y: box.maxY))
        path.addQuadCurve(to: CGPoint(x: box.minX, y: box.maxY - r), control: CGPoint(x: box.minX, y: box.maxY))
        if edge == .left {
            path.addLine(to: CGPoint(x: box.minX, y: clampedY + tailHalf))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: box.minX, y: clampedY - tailHalf))
        }
        path.addLine(to: CGPoint(x: box.minX, y: box.minY + r))
        path.addQuadCurve(to: CGPoint(x: box.minX + r, y: box.minY), control: CGPoint(x: box.minX, y: box.minY))
        path.closeSubpath()

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: NSColor.black.withAlphaComponent(0.26).cgColor)
        context.setFillColor(ink.color.cgColor)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()

        if !text.isEmpty {
            let layout = Self.buildCalloutLayout(
                text: text,
                in: box,
                desiredFontSize: calloutBaseFontSize,
                color: ink.contrastingTextColor,
                allowShrink: true
            )
            let insetX = box.minX + layout.padX
            context.saveGState()
            context.clip(to: box.insetBy(dx: 2, dy: 2))
            for (index, line) in layout.lines.enumerated() {
                context.saveGState()
                context.translateBy(x: insetX, y: layout.startY + layout.font.ascender + CGFloat(index) * layout.lineHeight)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                context.textPosition = .zero
                CTLineDraw(line, context)
                context.restoreGState()
            }
            context.restoreGState()
        }
    }
}
