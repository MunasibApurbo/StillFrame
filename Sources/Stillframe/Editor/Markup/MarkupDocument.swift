import AppKit

final class MarkupDocument {
    private enum HistoryStep {
        case append(Annotation)
        case replace(index: Int, before: Annotation, after: Annotation)
        case delete(index: Int, mark: Annotation)

        mutating func offsetBy(dx: CGFloat, dy: CGFloat) {
            switch self {
            case .append(var mark):
                mark.offsetBy(dx: dx, dy: dy)
                self = .append(mark)
            case .replace(let index, var before, var after):
                before.offsetBy(dx: dx, dy: dy)
                after.offsetBy(dx: dx, dy: dy)
                self = .replace(index: index, before: before, after: after)
            case .delete(let index, var mark):
                mark.offsetBy(dx: dx, dy: dy)
                self = .delete(index: index, mark: mark)
            }
        }
    }

    let source: CGImage
    let sourceID = UUID()
    let logicalScale: CGFloat
    var bounds: CGRect { CGRect(x: 0, y: 0, width: source.width, height: source.height) }
    var selection: CGRect?
    var backdrop = CanvasBackdrop() { didSet { if oldValue != backdrop { revision &+= 1 } } }
    var selectedAnnotationID: UUID?
    private(set) var annotations: [Annotation] = []
    private var history: [HistoryStep] = []
    private var redoHistory: [HistoryStep] = []
    private(set) var revision: UInt64 = 0

    var undone: [Annotation] {
        redoHistory.compactMap {
            if case .append(let mark) = $0 { return mark }
            return nil
        }
    }

    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !redoHistory.isEmpty }

    init(source: CGImage, selection: CGRect? = nil, logicalScale: CGFloat = 1) {
        self.source = source
        self.selection = selection
        self.logicalScale = max(1, logicalScale)
    }

    func nextCounterNumber() -> Int {
        (annotations.filter { $0.tool == .counter }.map(\.counterNumber).max() ?? 0) + 1
    }

    func annotation(for id: UUID?) -> Annotation? {
        guard let id else { return nil }
        return annotations.first { $0.id == id }
    }

    func append(_ mark: Annotation) {
        annotations.append(mark)
        history.append(.append(mark))
        redoHistory.removeAll()
        revision &+= 1
    }

    func replaceAnnotation(id: UUID, with updated: Annotation, recordUndo: Bool = true, coalesce: Bool = false) {
        guard let idx = annotations.firstIndex(where: { $0.id == id }) else { return }
        let before = annotations[idx]
        guard before != updated else { return }
        annotations[idx] = updated
        if recordUndo {
            if coalesce,
               case .replace(let prevIdx, let initialBefore, _) = history.last,
               prevIdx == idx {
                history[history.count - 1] = .replace(index: idx, before: initialBefore, after: updated)
            } else {
                history.append(.replace(index: idx, before: before, after: updated))
            }
            redoHistory.removeAll()
        }
        revision &+= 1
    }

    func commitMutation(id: UUID, from before: Annotation) {
        guard let idx = annotations.firstIndex(where: { $0.id == id }) else { return }
        let after = annotations[idx]
        guard before != after else { return }
        history.append(.replace(index: idx, before: before, after: after))
        redoHistory.removeAll()
        revision &+= 1
    }

    @discardableResult
    func deleteAnnotation(id: UUID) -> Bool {
        guard let idx = annotations.firstIndex(where: { $0.id == id }) else { return false }
        let removed = annotations.remove(at: idx)
        if selectedAnnotationID == id { selectedAnnotationID = nil }
        history.append(.delete(index: idx, mark: removed))
        redoHistory.removeAll()
        revision &+= 1
        return true
    }

    func undo() {
        guard let step = history.popLast() else { return }
        switch step {
        case .append:
            _ = annotations.popLast()
        case .replace(let index, let before, _):
            if annotations.indices.contains(index) { annotations[index] = before }
        case .delete(let index, let mark):
            annotations.insert(mark, at: min(index, annotations.count))
        }
        redoHistory.append(step)
        if let selected = selectedAnnotationID, !annotations.contains(where: { $0.id == selected }) {
            selectedAnnotationID = nil
        }
        revision &+= 1
    }

    func redo() {
        guard let step = redoHistory.popLast() else { return }
        switch step {
        case .append(let mark):
            annotations.append(mark)
        case .replace(let index, _, let after):
            if annotations.indices.contains(index) { annotations[index] = after }
        case .delete(let index, _):
            if annotations.indices.contains(index) { annotations.remove(at: index) }
        }
        history.append(step)
        if let selected = selectedAnnotationID, !annotations.contains(where: { $0.id == selected }) {
            selectedAnnotationID = nil
        }
        revision &+= 1
    }

    func moveSelection(to origin: CGPoint) {
        guard let old = selection else { return }
        let maxX = max(0, bounds.width - old.width)
        let maxY = max(0, bounds.height - old.height)
        let next = CGPoint(x: min(max(0, origin.x.rounded()), maxX),
                           y: min(max(0, origin.y.rounded()), maxY))
        let dx = next.x - old.minX, dy = next.y - old.minY
        guard dx != 0 || dy != 0 else { return }
        selection = CGRect(origin: next, size: old.size)
        for i in annotations.indices { annotations[i].offsetBy(dx: dx, dy: dy) }
        for i in history.indices { history[i].offsetBy(dx: dx, dy: dy) }
        for i in redoHistory.indices { redoHistory[i].offsetBy(dx: dx, dy: dy) }
        revision &+= 1
    }

    var snapshot: MarkupSnapshot {
        MarkupSnapshot(source: source, sourceID: sourceID, selection: selection, annotations: annotations,
                       logicalScale: logicalScale, backdrop: backdrop)
    }

    func rendered() throws -> CGImage { try snapshot.rendered() }
}

struct MarkupSnapshot: Sendable {
    let source: CGImage
    let sourceID: UUID
    let selection: CGRect?
    let annotations: [Annotation]
    let logicalScale: CGFloat
    let backdrop: CanvasBackdrop

    init(source: CGImage, sourceID: UUID = UUID(), selection: CGRect?, annotations: [Annotation],
         logicalScale: CGFloat, backdrop: CanvasBackdrop = CanvasBackdrop()) {
        self.source = source
        self.sourceID = sourceID
        self.selection = selection
        self.annotations = annotations
        self.logicalScale = logicalScale
        self.backdrop = backdrop
    }

    @concurrent func renderForExport(downscaleTo1x: Bool = false) async throws -> CGImage {
        let image = try rendered()
        if downscaleTo1x && logicalScale > 1.01 {
            return Self.downscale(image, factor: logicalScale)
        }
        return image
    }

    static func downscale(_ image: CGImage, factor: CGFloat) -> CGImage {
        guard factor > 1.01 else { return image }
        let w = max(1, Int((CGFloat(image.width) / factor).rounded()))
        let h = max(1, Int((CGFloat(image.height) / factor).rounded()))
        let space = ImageFile.rgbColorSpace(for: image)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    func rendered() throws -> CGImage {
        let bounds = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        guard let box = selection?.integral.intersection(bounds), !box.isNull, box.width >= 1, box.height >= 1 else {
            throw FileFailure.crop
        }
        guard let crop = box == bounds ? source : source.cropping(to: box) else { throw FileFailure.crop }

        let colorSpace = ImageFile.rgbColorSpace(for: source)

        let contentImage: CGImage
        if annotations.isEmpty {
            contentImage = crop
        } else {
            guard let context = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw FileFailure.encode }
            context.draw(crop, in: CGRect(origin: .zero, size: box.size))
            context.translateBy(x: -box.minX, y: box.height + box.minY)
            context.scaleBy(x: 1, y: -1)
            Annotation.drawSet(annotations, in: context, clipBox: box, source: source, sourceID: sourceID, useCache: true)
            guard let image = context.makeImage() else { throw FileFailure.encode }
            contentImage = image
        }

        guard backdrop.enabled else { return contentImage }

        let geom = backdrop.outputGeometry(for: box.size, scale: logicalScale)
        let outW = max(1, Int(geom.canvasSize.width))
        let outH = max(1, Int(geom.canvasSize.height))
        guard outW <= ImageFile.maxOutputDimension, outH <= ImageFile.maxOutputDimension else {
            throw FileFailure.encode
        }
        guard let outer = CGContext(
            data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw FileFailure.encode }

        backdrop.drawBackground(in: outer, size: geom.canvasSize)

        let radius = min(backdrop.cornerRadius * max(1, logicalScale), min(box.width, box.height) / 2)
        // Convert top-left contentRect to CoreGraphics bottom-up coordinates
        let cgContentRect = CGRect(
            x: geom.contentRect.minX,
            y: CGFloat(outH) - geom.contentRect.maxY,
            width: geom.contentRect.width,
            height: geom.contentRect.height
        )
        let cardPath = CGPath(roundedRect: cgContentRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        if backdrop.shadow > 0.01 {
            outer.saveGState()
            outer.setShadow(
                offset: CGSize(width: 0, height: -12 * max(1, logicalScale)),
                blur: 28 * backdrop.shadow * max(1, logicalScale),
                color: NSColor.black.withAlphaComponent(0.42 * backdrop.shadow).cgColor
            )
            outer.addPath(cardPath)
            outer.setFillColor(NSColor.black.cgColor)
            outer.fillPath()
            outer.restoreGState()
        }

        outer.saveGState()
        outer.addPath(cardPath)
        outer.clip()
        outer.draw(contentImage, in: cgContentRect)
        outer.restoreGState()

        if radius > 0.5 || backdrop.isLightBackground {
            outer.saveGState()
            let rim = backdrop.isLightBackground
                ? NSColor.black.withAlphaComponent(0.10).cgColor
                : NSColor.white.withAlphaComponent(0.18).cgColor
            outer.setStrokeColor(rim)
            outer.setLineWidth(max(1, logicalScale))
            outer.addPath(cardPath)
            outer.strokePath()
            outer.restoreGState()
        }

        guard let framed = outer.makeImage() else { throw FileFailure.encode }
        return framed
    }
}
