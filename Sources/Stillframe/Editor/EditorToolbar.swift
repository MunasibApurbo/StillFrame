import AppKit
import SwiftUI

/// Builds and synchronizes the floating markup tools and action strip in the editor.
@MainActor final class EditorTools: NSObject, NSPopoverDelegate {
    private static var strokePreviewCache: [Int: NSImage] = [:]
    private static var inkSwatchCache: [String: NSImage] = [:]

    let marks: ToolStrip
    let actions = ToolStrip(vertical: false)
    let hudPill = GlassPillBanner()
    let sizePill = GlassPillBanner()
    private var buttons: [MarkTool: ToolButton] = [:]
    private var colorButton: ToolButton!
    private var widthButton: ToolButton!
    private(set) var backdropButton: ToolButton?
    private(set) var shareButton: ToolButton?
    private var undoButton: ToolButton?
    private var redoButton: ToolButton?
    private var activeSizeView: SizeMenuSliderView?
    private var activePresetItems: [NSMenuItem] = []
    private var activeMenuTool: MarkTool?
    private var backdropPopover: NSPopover?
    private var appliedInk: Ink?
    weak var canvas: EditorCanvas?
    private let functions: FunctionConfig
    private let shortcuts: ShortcutConfig

    func toolButton(for tool: MarkTool) -> ToolButton? { buttons[tool] }

    init(canvas: EditorCanvas, functions: FunctionConfig = .default, shortcuts: ShortcutConfig = .default) {
        self.canvas = canvas
        self.functions = functions
        self.shortcuts = shortcuts

        var tools = functions.enabledTools
        if !tools.contains(.select) { tools.insert(.select, at: 0) }
        marks = ToolStrip(vertical: true, columns: 1)
        super.init()

        for tool in tools {
            let tip = shortcuts.tooltip(tool.title, for: ShortcutAction.from(tool: tool))
            let button = ToolButton(tip, symbol: tool.symbol) { [weak canvas] in canvas?.setTool(tool) }
            button.usesExternalSelectionPill = true
            if tool != .select {
                button.onSecondaryClick = { [weak self, weak canvas, weak button] in
                    guard let self, let canvas, let button else { return }
                    if canvas.tool != tool {
                        canvas.setTool(tool)
                    }
                    self.widthMenu(at: button, for: tool)
                }
            }
            buttons[tool] = button
            marks.add(button)
        }
        marks.divider()
        colorButton = ToolButton("Color", symbol: "circle.fill") { [weak self] in self?.colorMenu() }
        colorButton.onSecondaryClick = { [weak self] in self?.colorMenu() }
        marks.add(colorButton)
        widthButton = ToolButton("Stroke", symbol: "line.3.horizontal.decrease") { [weak self] in self?.widthMenu() }
        widthButton.onSecondaryClick = { [weak self] in self?.widthMenu() }
        marks.add(widthButton)

        let primaryItem = functions.primaryAction.toolbarItem
        var items = FunctionConfig.sanitizedActions(functions.enabledActions, primary: functions.primaryAction)
        if items.isEmpty { items = [primaryItem] }

        for (idx, item) in items.enumerated() {
            if idx > 0, items[idx - 1].isHistory != item.isHistory {
                actions.divider()
            }
            let tip = shortcuts.tooltip(item.title, for: item.shortcut)
            switch item {
            case .undo:
                let b = ToolButton(tip, symbol: item.symbol) { [weak canvas] in canvas?.undoMark() }
                undoButton = b
                actions.add(b)
            case .redo:
                let b = ToolButton(tip, symbol: item.symbol) { [weak canvas] in canvas?.redoMark() }
                redoButton = b
                actions.add(b)
            default:
                let isPrimary = item == primaryItem
                let label = isPrimary ? item.title : ""
                let textWidth = isPrimary
                    ? ceil((label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width)
                    : 0
                let width: CGFloat = isPrimary ? max(74, textWidth + 42) : 28
                let button = ToolButton(tip, symbol: item.symbol, label: label) { [weak self, weak canvas] in
                    if item == .share { self?.shareMenu() }
                    else if item == .backdrop { self?.showBackdropPopover() }
                    else if let action = item.editorAction { canvas?.perform(action) }
                }
                if isPrimary { button.accent = true }
                if item == .share { shareButton = button }
                if item == .backdrop { backdropButton = button }
                actions.add(button, length: width)
            }
        }
        actions.divider()
        let dragGrip = DragGripButton("Drag image to another app", symbol: "arrow.up.forward.square") { [weak canvas] in
            canvas?.exportTemporaryDragFile()
        }
        actions.add(dragGrip)
        actions.add(ToolButton("Close (Esc)", symbol: "xmark") { [weak canvas] in canvas?.perform(.cancel) })
    }

    func refresh() {
        guard let canvas else { return }
        for (tool, button) in buttons { button.active = canvas.tool == tool }
        marks.select(buttons[canvas.tool])
        let activeInk = canvas.selectedAnnotation?.ink ?? canvas.ink
        if appliedInk != activeInk {
            appliedInk = activeInk
            colorButton.customTint = activeInk.color
        }
        let activeTool = canvas.selectedAnnotation?.tool ?? canvas.tool
        let widthTip: String
        switch activeTool {
        case .blur: widthTip = "Blur Intensity"
        case .spotlight: widthTip = "Spotlight Dim"
        case .redact: widthTip = "Pixelate Size"
        case .text, .callout: widthTip = "Text Size"
        case .select: widthTip = "Stroke"
        default: widthTip = "\(activeTool.title) Size"
        }
        if widthButton.toolTip != widthTip {
            widthButton.toolTip = widthTip
            widthButton.setAccessibilityLabel(widthTip)
        }
        backdropButton?.active = canvas.document.backdrop.enabled
        if let undoButton {
            let enabled = canvas.document.canUndo
            if undoButton.isEnabled != enabled {
                undoButton.isEnabled = enabled
                undoButton.alphaValue = enabled ? 1 : 0.34
            }
        }
        if let redoButton {
            let enabled = canvas.document.canRedo
            if redoButton.isEnabled != enabled {
                redoButton.isEnabled = enabled
                redoButton.alphaValue = enabled ? 1 : 0.34
            }
        }
    }

    var isShowingBackdropPopover: Bool { backdropPopover?.isShown == true }

    func closePopovers() {
        backdropPopover?.close()
        backdropPopover = nil
    }

    static func preferredPopoverEdge(for anchor: NSView) -> NSRectEdge {
        guard let window = anchor.window else { return anchor.isFlipped ? .minY : .maxY }
        let inWindow = anchor.convert(anchor.bounds, to: nil)
        let inBottomHalf = inWindow.midY < window.frame.height * 0.5
        if inBottomHalf {
            return anchor.isFlipped ? .minY : .maxY
        }
        return anchor.isFlipped ? .maxY : .minY
    }

    func showBackdropPopover() {
        guard let canvas else { return }
        if let existing = backdropPopover, existing.isShown {
            existing.close()
            backdropPopover = nil
            return
        }
        if !canvas.document.backdrop.enabled {
            var enabledBackdrop = canvas.document.backdrop
            enabledBackdrop.enabled = true
            canvas.setBackdrop(enabledBackdrop)
        }
        let anchor = backdropButton ?? shareButton ?? actions
        let view = BackdropControlsView(backdrop: canvas.document.backdrop) { [weak canvas] next in
            canvas?.setBackdrop(next)
        }
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = .preferredContentSize
        controller.safeAreaRegions = []
        let contentSize = controller.view.fittingSize
        controller.view.frame = CGRect(origin: .zero, size: contentSize)

        let pop = NSPopover()
        pop.behavior = .transient
        pop.delegate = self
        pop.contentSize = contentSize
        pop.contentViewController = controller
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: Self.preferredPopoverEdge(for: anchor))
        if let hostLevel = anchor.window?.level.rawValue,
           let popWindow = controller.view.window,
           popWindow.level.rawValue <= hostLevel {
            popWindow.level = NSWindow.Level(rawValue: hostLevel + 1)
        }
        backdropPopover = pop
    }

    func popoverDidClose(_ notification: Notification) {
        backdropPopover = nil
        canvas?.refresh()
    }

    private func colorMenu() {
        guard let canvas else { return }
        let currentInk = canvas.selectedAnnotation?.ink ?? canvas.ink
        let menu = NSMenu()
        for (i, ink) in Ink.palette.enumerated() {
            let item = NSMenuItem(title: ink.name, action: #selector(chooseColor(_:)), keyEquivalent: "")
            item.image = Self.swatchImage(for: ink)
            item.tag = i
            item.target = self
            item.state = ink == currentInk ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Custom", action: #selector(customColor), keyEquivalent: "").target = self
        pop(menu, at: colorButton, beside: true)
    }

    @objc private func chooseColor(_ item: NSMenuItem) {
        canvas?.setInk(Ink.palette[item.tag], keepTextEditing: true)
    }
    @objc private func customColor() {
        guard let canvas else { return }
        let panel = NSColorPanel.shared
        panel.color = (canvas.selectedAnnotation?.ink ?? canvas.ink).color
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.level = .popUpMenu
        panel.orderFront(nil)
    }
    @objc private func colorChanged(_ panel: NSColorPanel) {
        guard let rgb = panel.color.usingColorSpace(.sRGB) else { return }
        canvas?.setInk(
            Ink(name: "Custom", r: rgb.redComponent, g: rgb.greenComponent, b: rgb.blueComponent),
            keepTextEditing: true,
            coalesce: true
        )
    }

    func sizeMenu(for tool: MarkTool? = nil) -> NSMenu {
        let menu = NSMenu()
        let selected = tool == nil ? canvas?.selectedAnnotation : nil
        let activeTool = tool ?? selected?.tool ?? canvas?.tool ?? .select
        activeMenuTool = activeTool
        let currentWidth = selected.map { $0.strength ?? ($0.width * (canvas?.imageScaleX ?? 1)) } ?? canvas?.effectiveStrength(for: activeTool) ?? 4
        let headerTitle: String
        switch activeTool {
        case .blur: headerTitle = "Blur Intensity"
        case .spotlight: headerTitle = "Spotlight Dim"
        case .redact: headerTitle = "Pixelate Size"
        case .select: headerTitle = "Stroke Size"
        default: headerTitle = "\(activeTool.title) Size"
        }
        let sliderView = SizeMenuSliderView(
            title: headerTitle,
            value: currentWidth,
            range: EditorCanvas.strokeWidthRange,
            valueFormatter: { [weak canvas] value in
                Self.formattedSizeLabel(value, tool: activeTool, scaleX: canvas?.imageScaleX ?? 1)
            },
            onChange: { [weak self, weak canvas] value in
                canvas?.setWidth(value, keepTextEditing: true, showHUD: false, coalesce: true, targetTool: activeTool)
                let rounded = Int(value.rounded())
                for item in self?.activePresetItems ?? [] {
                    item.state = item.tag == rounded ? .on : .off
                }
            }
        )
        activeSizeView = sliderView
        let sliderItem = NSMenuItem()
        sliderItem.view = sliderView
        menu.addItem(sliderItem)
        menu.addItem(.separator())

        var presets: [NSMenuItem] = []
        let currentInt = Int(currentWidth.rounded())
        for width in [1, 2, 4, 7, 10, 14, 20] {
            let title: String
            switch activeTool {
            case .blur:
                title = "\(Annotation.blurPercent(for: CGFloat(width)))% · \(Self.blurPresetName(width))"
            case .spotlight:
                title = "\(Annotation.spotlightDimPercent(for: CGFloat(width)))% · \(Self.spotlightPresetName(width))"
            default:
                title = "\(width) pt"
            }
            let item = NSMenuItem(title: title, action: #selector(chooseWidth(_:)), keyEquivalent: "")
            item.tag = width
            item.target = self
            item.state = width == currentInt ? .on : .off
            item.image = (activeTool == .blur || activeTool == .spotlight) ? nil : Self.strokePreviewImage(for: width)
            menu.addItem(item)
            presets.append(item)
        }
        activePresetItems = presets

        if activeTool == .blur || activeTool == .spotlight {
            menu.addItem(.separator())
            let currentShape = selected?.shape
                ?? (activeTool == .blur ? canvas?.blurShape : canvas?.spotlightShape)
                ?? .roundedRect
            let rectItem = NSMenuItem(title: RegionShape.roundedRect.title, action: #selector(chooseRoundedShape), keyEquivalent: "")
            rectItem.target = self
            rectItem.state = currentShape == .roundedRect ? .on : .off
            menu.addItem(rectItem)

            let ovalItem = NSMenuItem(title: RegionShape.ellipse.title, action: #selector(chooseOvalShape), keyEquivalent: "")
            ovalItem.target = self
            ovalItem.state = currentShape == .ellipse ? .on : .off
            menu.addItem(ovalItem)

            menu.addItem(.separator())
            if activeTool == .blur {
                let frosted = selected?.frostedStyle ?? canvas?.blurFrosted ?? false
                let frostItem = NSMenuItem(title: "Frosted Glass", action: #selector(toggleBlurFrosted), keyEquivalent: "")
                frostItem.target = self
                frostItem.state = frosted ? .on : .off
                menu.addItem(frostItem)
            } else {
                let softBackdrop = selected?.softBackdrop ?? canvas?.spotlightSoftBackdrop ?? true
                let defocusItem = NSMenuItem(title: "Soft Background Blur", action: #selector(toggleSpotlightDefocus), keyEquivalent: "")
                defocusItem.target = self
                defocusItem.state = softBackdrop ? .on : .off
                menu.addItem(defocusItem)

                let tinted = selected?.tintedBorder ?? canvas?.spotlightTintActive ?? false
                let tintItem = NSMenuItem(title: "Tint Border with Color", action: #selector(toggleSpotlightTint), keyEquivalent: "")
                tintItem.target = self
                tintItem.state = tinted ? .on : .off
                menu.addItem(tintItem)
            }
        }
        return menu
    }

    private func widthMenu(at anchor: NSView? = nil, for tool: MarkTool? = nil) {
        let targetButton = anchor ?? widthButton!
        let menu = sizeMenu(for: tool)
        pop(menu, at: targetButton, beside: true)
        activeSizeView = nil
        activePresetItems = []
        activeMenuTool = nil
    }

    private static func blurPresetName(_ width: Int) -> String {
        switch width {
        case 1: return "Soft"
        case 2: return "Light"
        case 4: return "Medium"
        case 7: return "Strong"
        case 10: return "Heavy"
        case 14: return "Dense"
        default: return "Maximum"
        }
    }

    private static func spotlightPresetName(_ width: Int) -> String {
        switch width {
        case 1: return "Light"
        case 2: return "Subtle"
        case 4: return "Balanced"
        case 7: return "Focused"
        case 10: return "Deep"
        case 14: return "Dark"
        default: return "Theater"
        }
    }

    private static func formattedSizeLabel(_ value: CGFloat, tool: MarkTool, scaleX: CGFloat) -> String {
        let widthInt = Int(value.rounded())
        if tool == .text {
            let px = Int(Annotation(tool: .text, points: [], ink: .palette[0], width: value / max(0.0001, scaleX)).fontSize.rounded())
            return "\(widthInt) pt · \(px) px"
        }
        if tool == .callout {
            let px = Int(Annotation(tool: .callout, points: [], ink: .palette[0], width: value / max(0.0001, scaleX)).calloutBaseFontSize.rounded())
            return "\(widthInt) pt · \(px) px"
        }
        if tool == .blur {
            return "\(Annotation.blurPercent(for: value))%"
        }
        if tool == .spotlight {
            return "\(Annotation.spotlightDimPercent(for: value))% dim"
        }
        return "\(widthInt) pt"
    }

    private static func swatchImage(for ink: Ink) -> NSImage {
        if let cached = inkSwatchCache[ink.name] { return cached }
        let img = NSImage(size: CGSize(width: 14, height: 14), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
            ink.color.setFill()
            path.fill()
            NSColor.labelColor.withAlphaComponent(0.24).setStroke()
            path.lineWidth = 0.9
            path.stroke()
            return true
        }
        inkSwatchCache[ink.name] = img
        return img
    }

    private static func strokePreviewImage(for width: Int) -> NSImage {
        if let cached = strokePreviewCache[width] { return cached }
        let canvasSize = CGSize(width: 14, height: 14)
        let dotSize = min(12, max(2.5, 2 + CGFloat(width) * 0.5))
        let img = NSImage(size: canvasSize, flipped: false) { rect in
            NSColor.labelColor.setFill()
            let inset = (rect.width - dotSize) / 2
            NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset)).fill()
            return true
        }
        img.isTemplate = true
        strokePreviewCache[width] = img
        return img
    }

    @objc private func chooseWidth(_ item: NSMenuItem) {
        canvas?.setWidth(CGFloat(item.tag), keepTextEditing: true, targetTool: activeMenuTool)
    }
    @objc private func chooseRoundedShape() {
        canvas?.setRegionShape(.roundedRect, for: activeMenuTool ?? canvas?.selectedAnnotation?.tool ?? canvas?.tool ?? .spotlight)
    }
    @objc private func chooseOvalShape() {
        canvas?.setRegionShape(.ellipse, for: activeMenuTool ?? canvas?.selectedAnnotation?.tool ?? canvas?.tool ?? .spotlight)
    }
    @objc private func toggleBlurFrosted() {
        let current = canvas?.selectedAnnotation?.frostedStyle ?? canvas?.blurFrosted ?? false
        canvas?.setBlurFrosted(!current)
    }
    @objc private func toggleSpotlightDefocus() {
        let current = canvas?.selectedAnnotation?.softBackdrop ?? canvas?.spotlightSoftBackdrop ?? true
        canvas?.setSpotlightSoftBackdrop(!current)
    }
    @objc private func toggleSpotlightTint() {
        let current = canvas?.selectedAnnotation?.tintedBorder ?? canvas?.spotlightTintActive ?? false
        canvas?.setSpotlightTintedBorder(!current)
    }

    func buildShareMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, symbol, selector) in [
            ("Share", "square.and.arrow.up", #selector(share)),
            ("Upload Link", "link", #selector(link)),
            ("OCR (Copy Text)", "text.viewfinder", #selector(ocr)),
            ("Auto-Redact Sensitive", "eye.slash", #selector(autoRedact)),
            ("Background Frame", "rectangle.inset.filled", #selector(backdrop)),
            ("Combine with Images", "rectangle.stack", #selector(stitch)),
            ("Pin", "pin", #selector(pin)),
            ("Copy + Save", "doc.on.doc", #selector(copyAndSave)),
            ("Save As", "square.and.arrow.down", #selector(saveAs)),
            ("Print", "printer", #selector(printImage))
        ] {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .regular, scale: .medium))
        }

        let aspectItem = NSMenuItem(title: "Crop Aspect Ratio", action: nil, keyEquivalent: "")
        aspectItem.image = NSImage(systemSymbolName: "aspectratio", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular, scale: .medium))
        let aspectMenu = NSMenu()
        let resetItem = NSMenuItem(title: "Full Image", action: #selector(chooseAspectRatio(_:)), keyEquivalent: "")
        resetItem.target = self
        resetItem.representedObject = CropAspectRatio.free
        aspectMenu.addItem(resetItem)
        aspectMenu.addItem(.separator())
        let currentAspect = canvas?.document.selection.map { $0.width / max(1, $0.height) }
        for ratio in CropAspectRatio.allCases where ratio != .free {
            let entry = NSMenuItem(title: ratio.title, action: #selector(chooseAspectRatio(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = ratio
            if let currentAspect, let r = ratio.ratio, abs(currentAspect - r) < 0.02 {
                entry.state = .on
            }
            aspectMenu.addItem(entry)
        }
        aspectItem.submenu = aspectMenu
        menu.insertItem(aspectItem, at: 6)
        menu.insertItem(.separator(), at: 6)
        return menu
    }

    private func shareMenu() {
        guard let anchor = shareButton ?? actions.subviews.first else { return }
        pop(buildShareMenu(), at: anchor)
    }

    @objc private func chooseAspectRatio(_ item: NSMenuItem) {
        guard let ratio = item.representedObject as? CropAspectRatio else { return }
        canvas?.applyCropAspectRatio(ratio)
    }

    private func pop(_ menu: NSMenu, at button: NSView, beside: Bool = false) {
        let point = beside
            ? NSPoint(x: button.bounds.width + 6, y: 0)
            : NSPoint(x: 0, y: button.isFlipped ? button.bounds.height + 4 : -4)
        menu.popUp(positioning: nil, at: point, in: button)
    }

    @objc private func share() { canvas?.perform(.share) }
    @objc private func ocr() { canvas?.perform(.ocr) }
    @objc private func autoRedact() { canvas?.perform(.autoRedact) }
    @objc private func backdrop() { showBackdropPopover() }
    @objc private func stitch() { canvas?.perform(.stitch) }
    @objc private func pin() { canvas?.perform(.pin) }
    @objc private func copyAndSave() { canvas?.perform(.copyAndSave) }
    @objc private func link() { canvas?.perform(.link) }
    @objc private func search() { canvas?.perform(.search) }
    @objc private func webEdit() { canvas?.perform(.webEdit) }
    @objc private func printImage() { canvas?.perform(.printImage) }
    @objc private func saveAs() { canvas?.perform(.saveAs) }
}
