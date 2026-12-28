import AppKit
import SwiftUI

/// Manages floating corner Quick Access preview cards with drag-out file export and one-click actions.
@MainActor final class QuickAccessManager {
    private final class CardPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private struct Entry {
        let id: UUID
        let image: CGImage
        let logicalScale: CGFloat
        let title: String
        let panel: CardPanel
    }

    unowned let owner: AppController
    private var entries: [Entry] = []
    private let cardSize = CGSize(width: 244, height: 178)

    init(owner: AppController) {
        self.owner = owner
    }

    var activeCount: Int { entries.count }

    func present(_ image: CGImage, title: String, logicalScale: CGFloat = 1) {
        let id = UUID()
        if entries.count >= 4, let oldest = entries.first {
            dismiss(id: oldest.id)
        }

        let panel = CardPanel(
            contentRect: CGRect(origin: .zero, size: cardSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false

        let view = QuickAccessCardView(
            image: image,
            onDragFile: { [weak self] in self?.stageDragFile(image, logicalScale: logicalScale) },
            onCopy: { [weak self] in self?.copy(id: id) },
            onSave: { [weak self] in self?.save(id: id) },
            onEdit: { [weak self] in self?.annotate(id: id) },
            onPin: { [weak self] in self?.pin(id: id) },
            onOCR: { [weak self] in self?.ocr(id: id) },
            onClose: { [weak self] in self?.dismiss(id: id) }
        )

        let host = NSHostingController(rootView: view)
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
        applyConfiguredAppearance(to: panel)
        panel.contentView = makeAdaptiveOverlaySurface(
            frame: CGRect(origin: .zero, size: cardSize),
            cornerRadius: Corner.control + 4,
            interactive: false,
            for: panel.effectiveAppearance,
            content: host.view
        )

        entries.append(Entry(id: id, image: image, logicalScale: logicalScale, title: title, panel: panel))
        layoutCards(animated: false)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    private var anchorScreen: NSScreen?

    func dismissAll() {
        for entry in entries {
            entry.panel.orderOut(nil)
            entry.panel.contentView = nil
            entry.panel.close()
        }
        entries.removeAll()
        anchorScreen = nil
    }

    private func entry(for id: UUID) -> Entry? {
        entries.first { $0.id == id }
    }

    private func exportReadyImage(_ image: CGImage, logicalScale: CGFloat) -> CGImage {
        if owner.state.functions.downscaleTo1x && logicalScale > 1.01 {
            return MarkupSnapshot.downscale(image, factor: logicalScale)
        }
        return image
    }

    private func stageDragFile(_ image: CGImage, logicalScale: CGFloat) -> URL? {
        try? ImageStitcher.writeTemporaryDragFile(
            exportReadyImage(image, logicalScale: logicalScale),
            format: owner.state.format,
            quality: owner.state.functions.exportQuality.value,
            prefix: owner.state.functions.filenamePrefix
        )
    }

    private func copy(id: UUID) {
        guard let item = entry(for: id) else { return }
        let img = exportReadyImage(item.image, logicalScale: item.logicalScale)
        dismiss(id: id)
        Task {
            do {
                let payload = try await CaptureClipboard.prepare(img)
                try CaptureClipboard.write(payload)
                owner.notice("Copied")
            } catch { owner.showError("Copy failed", error: error) }
        }
    }

    private func save(id: UUID) {
        guard let item = entry(for: id) else { return }
        let img = exportReadyImage(item.image, logicalScale: item.logicalScale)
        let folder = owner.state.folder
        let format = owner.state.format
        let quality = owner.state.functions.exportQuality.value
        let prefix = owner.state.functions.filenamePrefix
        let alsoCopy = owner.state.functions.copyOnSave
        dismiss(id: id)
        Task {
            do {
                let url = try await ImageFile.quickSave(img, to: folder, format: format, quality: quality, prefix: prefix)
                owner.state.record(url, image: img)
                if alsoCopy {
                    let payload = try await CaptureClipboard.prepare(img)
                    try CaptureClipboard.write(payload)
                }
                owner.notice(alsoCopy ? "Saved & Copied" : "Saved")
            } catch { owner.showError("Save failed", error: error) }
        }
    }

    private func annotate(id: UUID) {
        guard let item = entry(for: id) else { return }
        dismiss(id: id)
        owner.capture.edit(item.image, title: item.title, logicalScale: item.logicalScale)
    }

    private func pin(id: UUID) {
        guard let item = entry(for: id) else { return }
        dismiss(id: id)
        owner.pinImage(item.image, logicalScale: item.logicalScale)
    }

    private func ocr(id: UUID) {
        guard let item = entry(for: id) else { return }
        let img = item.image
        Task {
            do {
                let result = try await TextRecognition.recognize(img)
                let text = result.preferredCopyString
                if text.isEmpty {
                    owner.notice("No text found")
                } else {
                    try CaptureClipboard.writeText(text)
                    owner.notice("Copied \(text.count) chars")
                }
            } catch {
                owner.showError("Text recognition failed", error: error)
            }
        }
    }

    private func dismiss(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let removed = entries.remove(at: idx)
        removed.panel.orderOut(nil)
        removed.panel.contentView = nil
        removed.panel.close()
        if entries.isEmpty { anchorScreen = nil }
        layoutCards(animated: true)
    }

    private func layoutCards(animated: Bool) {
        if entries.isEmpty {
            anchorScreen = nil
            return
        }
        let screen = (anchorScreen ?? NSScreen.underPointer)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        if anchorScreen == nil { anchorScreen = NSScreen.underPointer }
        let corner = owner.state.functions.quickAccessCorner
        let margin: CGFloat = 16
        let gap: CGFloat = 10
        let x = corner == .bottomLeft ? screen.minX + margin : screen.maxX - cardSize.width - margin

        for (index, item) in entries.enumerated() {
            let y = screen.minY + margin + CGFloat(index) * (cardSize.height + gap)
            let frame = CGRect(x: x.rounded(), y: y.rounded(), width: cardSize.width, height: cardSize.height)
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    item.panel.animator().setFrame(frame, display: true)
                }
            } else {
                item.panel.setFrame(frame, display: true)
            }
        }
    }
}

private struct QuickAccessCardView: View {
    let image: CGImage
    let onDragFile: () -> URL?
    let onCopy: () -> Void
    let onSave: () -> Void
    let onEdit: () -> Void
    let onPin: () -> Void
    let onOCR: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.25))
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    DragOverlayRepresentable(
                        previewImage: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
                        provider: onDragFile
                    )
                        .help("Drag image to another app")

                    Text("\(image.width)×\(image.height)")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.60)))
                        .padding(6)
                        .allowsHitTesting(false)
                }
                .frame(height: 118)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8)
                )

                GlassCircleButton(symbol: "xmark", diameter: 22, iconSize: 9.5) {
                    onClose()
                }
                .padding(6)
                .help("Dismiss")
            }

            HStack(spacing: 6) {
                GlassCircleButton(symbol: "square.and.pencil", diameter: 26, iconSize: 11, action: onEdit)
                    .help("Annotate")
                GlassCircleButton(symbol: "text.viewfinder", diameter: 26, iconSize: 11, action: onOCR)
                    .help("Copy Text (OCR)")
                GlassCircleButton(symbol: "pin", diameter: 26, iconSize: 11, action: onPin)
                    .help("Pin")
                GlassCircleButton(symbol: "arrow.down.to.line", diameter: 26, iconSize: 11, action: onSave)
                    .help("Save")
                Spacer(minLength: 0)
                GlassCapsuleButton(title: "Copy", symbol: "doc.on.doc", tint: .accentColor,
                                   fontSize: 11, horizontalPadding: 11, verticalPadding: 5, action: onCopy)
            }
        }
        .padding(10)
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
    }
}

private struct DragOverlayRepresentable: NSViewRepresentable {
    let previewImage: NSImage?
    let provider: () -> URL?
    func makeNSView(context: Context) -> DragSurfaceView { DragSurfaceView(previewImage: previewImage, provider: provider) }
    func updateNSView(_ nsView: DragSurfaceView, context: Context) {
        nsView.previewImage = previewImage
        nsView.provider = provider
    }
}

private final class DragSurfaceView: NSView, NSDraggingSource {
    var previewImage: NSImage?
    var provider: () -> URL?
    private var startPoint: NSPoint?

    init(previewImage: NSImage?, provider: @escaping () -> URL?) {
        self.previewImage = previewImage
        self.provider = provider
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseUp(with event: NSEvent) {
        startPoint = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = startPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4,
              let url = provider() else { return }
        startPoint = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = previewImage ?? NSImage(contentsOf: url) ?? NSImage(size: NSSize(width: 80, height: 50))
        item.setDraggingFrame(bounds.insetBy(dx: 16, dy: 16), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : [.copy, .generic]
    }
}
