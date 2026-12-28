import AppKit

struct WindowTarget: Sendable {
    let id: CGWindowID
    let title: String
    let rect: CGRect
}

enum CanvasLayout { case display, fitted }

/// Shared visual constants for screenshot selection and active video recording overlays
/// so dimming alpha, outline casing, stroke widths, and corner handles stay identical.
enum SelectionFrameStyle {
    static let selectedMaskAlpha: CGFloat = 0.64
    static let hoverMaskAlpha: CGFloat = 0.46
    static let idleMaskAlpha: CGFloat = 0.28
    static let outerStrokeAlpha: CGFloat = 0.35
    static let outerStrokeWidth: CGFloat = 2.2
    static let innerStrokeAlpha: CGFloat = 0.95
    static let innerStrokeWidth: CGFloat = 1.2
    static let cornerHandleDiameter: CGFloat = 7
    static let cornerHandleStrokeAlpha: CGFloat = 0.45
    static let cornerHandleStrokeWidth: CGFloat = 1.0
    static let recordingHoleOutset: CGFloat = 1.0
    static let recordingOutlineOutset: CGFloat = 1.5
}

final class EditorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let canvas = contentView as? EditorCanvas {
            if event.keyCode == 53, event.modifierFlags.intersection(KeyCombo.modifierMask).isEmpty {
                if canvas.tools.isShowingBackdropPopover {
                    canvas.tools.closePopovers()
                    return true
                }
                if canvas.textField != nil {
                    canvas.finishText(commit: false)
                    return true
                }
                if canvas.document.selectedAnnotationID != nil {
                    canvas.document.selectedAnnotationID = nil
                    canvas.refresh()
                    return true
                }
                canvas.perform(.cancel)
                return true
            }
            if canvas.handleCommand(event) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class BackdropView: NSView {
    private let source: CGImage
    private let crisp: Bool

    init(source: CGImage, crisp: Bool) {
        self.source = source
        self.crisp = crisp
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func makeBackingLayer() -> CALayer {
        let backing = CALayer()
        backing.contents = source
        backing.contentsGravity = .resize
        backing.magnificationFilter = crisp ? .nearest : .linear
        backing.minificationFilter = .linear
        return backing
    }
}

/// GPU-accelerated 8× pixel magnifier loupe with center pixel reticle and live #RRGGBB readout.
final class MagnifierLoupeView: NSView {
    private let zoomLayer = CALayer()
    private let reticleLayer = CALayer()
    private let ringLayer = CALayer()
    private let badgeBackground = NSView()
    private let badge = NSTextField(labelWithString: "")
    private let source: CGImage
    private var lastSampledPixel: (Int, Int)?
    private(set) var currentHex: String = "#000000"

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(source: CGImage) {
        self.source = source
        super.init(frame: CGRect(x: 0, y: 0, width: 124, height: 118))
        wantsLayer = true

        let circleFrame = CGRect(x: 18, y: 2, width: 88, height: 88)
        zoomLayer.frame = circleFrame
        zoomLayer.cornerRadius = 44
        zoomLayer.masksToBounds = true
        zoomLayer.contents = source
        zoomLayer.magnificationFilter = .nearest
        zoomLayer.minificationFilter = .nearest
        layer?.addSublayer(zoomLayer)

        ringLayer.frame = circleFrame
        ringLayer.cornerRadius = 44
        ringLayer.borderWidth = 2
        ringLayer.borderColor = NSColor.white.withAlphaComponent(0.92).cgColor
        ringLayer.shadowColor = NSColor.black.withAlphaComponent(0.45).cgColor
        ringLayer.shadowOpacity = 1
        ringLayer.shadowRadius = 6
        ringLayer.shadowOffset = CGSize(width: 0, height: -2)
        layer?.addSublayer(ringLayer)

        let cellSize: CGFloat = 88.0 / 13.0
        reticleLayer.frame = CGRect(
            x: circleFrame.midX - cellSize / 2,
            y: circleFrame.midY - cellSize / 2,
            width: cellSize,
            height: cellSize
        )
        reticleLayer.borderWidth = 1.25
        reticleLayer.borderColor = NSColor.controlAccentColor.cgColor
        reticleLayer.cornerRadius = 1.5
        layer?.addSublayer(reticleLayer)

        badgeBackground.wantsLayer = true
        badgeBackground.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
        badgeBackground.layer?.cornerRadius = 9
        badgeBackground.layer?.masksToBounds = true
        badgeBackground.frame = CGRect(x: 18, y: 94, width: 88, height: 18)

        badge.alignment = .center
        badge.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        badge.textColor = .white
        badge.drawsBackground = false
        badge.isBezeled = false
        badge.isEditable = false
        badge.isSelectable = false
        badge.maximumNumberOfLines = 1
        badgeBackground.addSubview(badge)
        addSubview(badgeBackground)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(sourcePoint: CGPoint, viewPoint: CGPoint, in containerBounds: CGRect) {
        let px = min(max(0, Int(sourcePoint.x.rounded(.down))), max(0, source.width - 1))
        let py = min(max(0, Int(sourcePoint.y.rounded(.down))), max(0, source.height - 1))

        if lastSampledPixel?.0 != px || lastSampledPixel?.1 != py {
            lastSampledPixel = (px, py)
            let (patch, hex) = samplePatchAndHex(from: source, x: px, y: py)
            currentHex = hex
            badge.stringValue = "\(currentHex) · \(px),\(py)"
            let fitting = badge.sizeThatFits(NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
            let badgeW = min(bounds.width, max(88, ceil(fitting.width) + 12))
            let badgeX = ((bounds.width - badgeW) / 2).rounded()
            badgeBackground.frame = CGRect(x: badgeX, y: 94, width: badgeW, height: 18)
            let textH = min(18, ceil(fitting.height))
            badge.frame = CGRect(x: 4, y: ((18 - textH) / 2).rounded(), width: badgeW - 8, height: textH)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            zoomLayer.contents = patch
            CATransaction.commit()
        }

        let offset: CGFloat = 18
        let preferRight = viewPoint.x + offset + frame.width <= containerBounds.maxX - 8
        let preferBottom = viewPoint.y + offset + frame.height <= containerBounds.maxY - 8
        let x = preferRight ? viewPoint.x + offset : max(8, viewPoint.x - offset - frame.width)
        let y = preferBottom ? viewPoint.y + offset : max(8, viewPoint.y - offset - frame.height)
        let nextOrigin = CGPoint(x: x.rounded(), y: y.rounded())
        if frame.origin != nextOrigin {
            setFrameOrigin(nextOrigin)
        }
        if isHidden {
            isHidden = false
        }
    }

    private final class LoupeBuffer {
        let grid = 13
        var colorSpace: CGColorSpace?
        var context: CGContext?

        func ensureContext(for space: CGColorSpace) -> CGContext? {
            if let context, let existing = colorSpace, existing == space {
                return context
            }
            let next = CGContext(
                data: nil, width: grid, height: grid, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context = next
            colorSpace = space
            return next
        }
    }

    private static let backdropFill = CGColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 1)
    private let buffer = LoupeBuffer()

    private func samplePatchAndHex(from image: CGImage, x: Int, y: Int) -> (CGImage?, String) {
        let grid = buffer.grid
        let half = grid / 2
        let space = ImageFile.rgbColorSpace(for: image)
        guard let ctx = buffer.ensureContext(for: space) else {
            return (nil, "#000000")
        }
        ctx.setFillColor(Self.backdropFill)
        ctx.fill(CGRect(x: 0, y: 0, width: grid, height: grid))

        let srcBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let desired = CGRect(x: x - half, y: y - half, width: grid, height: grid)
        let clipped = desired.intersection(srcBounds)
        if !clipped.isNull, let crop = image.cropping(to: clipped) {
            let dx = Int(clipped.minX) - (x - half)
            let dyTop = Int(clipped.minY) - (y - half)
            let cgY = grid - dyTop - Int(clipped.height)
            ctx.draw(crop, in: CGRect(x: dx, y: cgY, width: Int(clipped.width), height: Int(clipped.height)))
        }
        let patch = ctx.makeImage()
        if let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self) {
            let offset = (half * ctx.bytesPerRow) + (half * 4)
            let a = Int(ptr[offset + 3])
            let r = a > 0 && a < 255 ? min(255, (Int(ptr[offset]) * 255 + a / 2) / a) : Int(ptr[offset])
            let g = a > 0 && a < 255 ? min(255, (Int(ptr[offset + 1]) * 255 + a / 2) / a) : Int(ptr[offset + 1])
            let b = a > 0 && a < 255 ? min(255, (Int(ptr[offset + 2]) * 255 + a / 2) / a) : Int(ptr[offset + 2])
            let hex = String(format: "#%02X%02X%02X", r, g, b)
            return (patch, hex)
        }
        return (patch, "#000000")
    }
}

/// Renders selection dimming, crosshair guides, focus rings, grips, and cached committed annotations.
final class OverlayView: NSView {
    private struct MarksCacheKey: Equatable {
        let revision: UInt64
        let crop: CGRect
        let imageRect: CGRect
        let backingScale: CGFloat
        let cornerRadius: CGFloat
        let hiddenID: UUID?
    }

    unowned let owner: EditorCanvas
    let crosshairH = CALayer()
    let crosshairV = CALayer()
    let windowFocusLayer = CALayer()
    private var cachedMarks: (key: MarksCacheKey, bounds: CGRect, image: CGImage)?

    init(owner: EditorCanvas) {
        self.owner = owner
        super.init(frame: .zero)
        wantsLayer = true
        for line in [crosshairH, crosshairV] {
            line.backgroundColor = NSColor.white.withAlphaComponent(0.68).cgColor
            line.shadowColor = NSColor.black.withAlphaComponent(0.65).cgColor
            line.shadowOpacity = 1
            line.shadowRadius = 0.75
            line.shadowOffset = .zero
            line.isHidden = true
            layer?.addSublayer(line)
        }
        windowFocusLayer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        windowFocusLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.06).cgColor
        windowFocusLayer.borderWidth = 2
        windowFocusLayer.cornerRadius = 12
        windowFocusLayer.opacity = 0
        layer?.addSublayer(windowFocusLayer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        windowFocusLayer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        windowFocusLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.06).cgColor
    }

    func updateCrosshair(at point: CGPoint?, visible: Bool, within rect: CGRect? = nil) {
        if !visible || point == nil {
            guard !crosshairH.isHidden || !crosshairV.isHidden else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            crosshairH.isHidden = true
            crosshairV.isHidden = true
            CATransaction.commit()
            return
        }
        let p = point!
        let area = rect ?? bounds
        guard area.width >= 1, area.height >= 1 else {
            guard !crosshairH.isHidden || !crosshairV.isHidden else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            crosshairH.isHidden = true
            crosshairV.isHidden = true
            CATransaction.commit()
            return
        }
        let x = min(area.maxX - 1, max(area.minX, p.x.rounded()))
        let y = min(area.maxY - 1, max(area.minY, p.y.rounded()))
        let nextH = CGRect(x: area.minX, y: y, width: area.width, height: 1)
        let nextV = CGRect(x: x, y: area.minY, width: 1, height: area.height)
        guard crosshairH.isHidden || crosshairV.isHidden || crosshairH.frame != nextH || crosshairV.frame != nextV else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        crosshairH.isHidden = false
        crosshairV.isHidden = false
        crosshairH.frame = nextH
        crosshairV.frame = nextV
        CATransaction.commit()
    }

    func updateWindowFocus(rect: CGRect?) {
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && window?.isVisible == true
        CATransaction.begin()
        CATransaction.setDisableActions(!animate)
        CATransaction.setAnimationDuration(0.13)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        if let rect {
            windowFocusLayer.frame = rect
            windowFocusLayer.opacity = 1
        } else {
            windowFocusLayer.opacity = 0
        }
        CATransaction.commit()
    }

    func clearCommittedMarksCache() {
        cachedMarks = nil
    }

    func drawCommittedMarks(
        in ctx: CGContext,
        crop: CGRect,
        viewRect: CGRect,
        imageRect: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat,
        cornerRadius: CGFloat = 0,
        hiddenID: UUID? = nil,
        document: MarkupDocument
    ) {
        let backingScale = max(1, window?.backingScaleFactor ?? 2)
        let renderBounds = CGRect(
            x: floor(viewRect.minX),
            y: floor(viewRect.minY),
            width: ceil(viewRect.maxX) - floor(viewRect.minX),
            height: ceil(viewRect.maxY) - floor(viewRect.minY)
        ).intersection(bounds.integral)
        guard !renderBounds.isNull, renderBounds.width >= 1, renderBounds.height >= 1 else { return }

        let key = MarksCacheKey(revision: document.revision, crop: crop, imageRect: imageRect, backingScale: backingScale, cornerRadius: cornerRadius, hiddenID: hiddenID)
        let compositeImage: CGImage
        if let cachedMarks, cachedMarks.key == key, cachedMarks.bounds == renderBounds {
            compositeImage = cachedMarks.image
        } else {
            let visibleAnnotations = hiddenID == nil
                ? document.annotations
                : document.annotations.filter { $0.id != hiddenID }
            let pixelW = max(1, Int((renderBounds.width * backingScale).rounded()))
            let pixelH = max(1, Int((renderBounds.height * backingScale).rounded()))
            let space = ImageFile.rgbColorSpace(for: document.source)
            guard let offscreen = CGContext(
                data: nil,
                width: pixelW,
                height: pixelH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                ctx.saveGState()
                if cornerRadius > 0.5 {
                    ctx.addPath(CGPath(roundedRect: viewRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
                    ctx.clip()
                } else {
                    ctx.clip(to: viewRect)
                }
                ctx.translateBy(x: imageRect.minX, y: imageRect.minY)
                ctx.scaleBy(x: scaleX, y: scaleY)
                Annotation.drawSet(visibleAnnotations, in: ctx, clipBox: crop, source: document.source, sourceID: document.sourceID, useCache: true)
                ctx.restoreGState()
                return
            }

            offscreen.translateBy(x: 0, y: CGFloat(pixelH))
            offscreen.scaleBy(x: backingScale, y: -backingScale)
            offscreen.translateBy(x: -renderBounds.minX, y: -renderBounds.minY)
            if cornerRadius > 0.5 {
                offscreen.addPath(CGPath(roundedRect: viewRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
                offscreen.clip()
            } else {
                offscreen.clip(to: viewRect)
            }
            offscreen.translateBy(x: imageRect.minX, y: imageRect.minY)
            offscreen.scaleBy(x: scaleX, y: scaleY)
            Annotation.drawSet(visibleAnnotations, in: offscreen, clipBox: crop, source: document.source, sourceID: document.sourceID, useCache: true)
            guard let rendered = offscreen.makeImage() else { return }
            cachedMarks = (key, renderBounds, rendered)
            compositeImage = rendered
        }

        ctx.saveGState()
        ctx.translateBy(x: renderBounds.minX, y: renderBounds.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(compositeImage, in: CGRect(origin: .zero, size: renderBounds.size))
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        owner.drawOverlay(in: ctx)
    }
}
