import AppKit
import Carbon.HIToolbox

enum EditorAction: String, Codable, Sendable {
    case copy, save, saveAs, copyAndSave, pin, share, link, search, webEdit, printImage, ocr, backdrop, autoRedact, stitch, cancel
}

enum ToolbarActionItem: String, CaseIterable, Codable, Identifiable, Sendable {
    case undo, redo, pin, ocr, backdrop, autoRedact, stitch, share, save, saveAs, copy, copyAndSave, link, search, webEdit, printImage
    var id: Self { self }

    var title: String { shortcut.title }
    var symbol: String { shortcut.symbol }
    var isHistory: Bool { self == .undo || self == .redo }

    var shortcut: ShortcutAction {
        switch self {
        case .undo: return .undo
        case .redo: return .redo
        case .pin: return .pin
        case .ocr: return .ocr
        case .backdrop: return .backdrop
        case .autoRedact: return .autoRedact
        case .stitch: return .stitch
        case .share: return .share
        case .save: return .save
        case .saveAs: return .saveAs
        case .copy: return .copy
        case .copyAndSave: return .copyAndSave
        case .link: return .link
        case .search: return .search
        case .webEdit: return .webEdit
        case .printImage: return .printImage
        }
    }

    var editorAction: EditorAction? { shortcut.editorAction }

    static let editableCases: [ToolbarActionItem] = [
        .undo, .redo, .pin, .ocr, .backdrop, .autoRedact, .share, .save, .copy
    ]
}

enum PrimaryEditorAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case copy, save, copyAndSave, pin
    var id: Self { self }

    var title: String {
        switch self {
        case .copy: return "Copy"
        case .save: return "Save"
        case .copyAndSave: return "Copy + Save"
        case .pin: return "Pin"
        }
    }

    var editorAction: EditorAction {
        switch self {
        case .copy: return .copy
        case .save: return .save
        case .copyAndSave: return .copyAndSave
        case .pin: return .pin
        }
    }

    var toolbarItem: ToolbarActionItem {
        switch self {
        case .copy: return .copy
        case .save: return .save
        case .copyAndSave: return .copyAndSave
        case .pin: return .pin
        }
    }
}

enum MenuBarClickAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case menu, capture, area, window, display, scroll, ocr, previous, studio
    var id: Self { self }

    var title: String {
        switch self {
        case .menu: return "Menu"
        case .capture: return "Capture"
        case .area: return "Area"
        case .window: return "Window"
        case .display: return "Screen"
        case .scroll: return "Scrolling"
        case .ocr: return "Recognize Text"
        case .previous: return "Previous Area"
        case .studio: return "Studio"
        }
    }
}

enum MenuBarRightClickAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case menu, capture, studio
    var id: Self { self }

    var title: String {
        switch self {
        case .menu: return "Menu"
        case .capture: return "Capture"
        case .studio: return "Studio"
        }
    }
}

enum MenuBarCaptureItem: String, CaseIterable, Codable, Identifiable, Sendable {
    case capture = "capture"
    case area, window, display, scroll, ocr, previous
    var id: Self { self }

    static let visibleCases: [MenuBarCaptureItem] = [.capture, .scroll, .ocr, .previous]
    static let defaultItems: [MenuBarCaptureItem] = [.capture, .scroll, .ocr]

    var title: String {
        switch self {
        case .capture: return "Capture"
        case .area: return "Area"
        case .window: return "Window"
        case .display: return "Screen"
        case .scroll: return "Scroll"
        case .ocr: return "OCR"
        case .previous: return "Prev"
        }
    }

    var fullTitle: String {
        switch self {
        case .capture: return "Capture"
        case .area: return "Area"
        case .window: return "Window"
        case .display: return "Screen"
        case .scroll: return "Scrolling"
        case .ocr: return "Recognize Text"
        case .previous: return "Previous Area"
        }
    }

    var symbol: String {
        switch self {
        case .capture, .area: return "viewfinder"
        case .window: return "macwindow"
        case .display: return "display"
        case .scroll: return "arrow.up.and.down.text.horizontal"
        case .ocr: return "text.viewfinder"
        case .previous: return "arrow.counterclockwise"
        }
    }

    var normalized: MenuBarCaptureItem {
        switch self {
        case .area, .window, .display: return .capture
        default: return self
        }
    }
}

enum ExportQuality: String, CaseIterable, Codable, Identifiable, Sendable {
    case best, high, compact
    var id: Self { self }

    var title: String {
        switch self {
        case .best: return "Best"
        case .high: return "High"
        case .compact: return "Compact"
        }
    }

    var value: CGFloat {
        switch self {
        case .best: return 0.96
        case .high: return 0.85
        case .compact: return 0.70
        }
    }
}

enum CaptureDelay: Int, CaseIterable, Codable, Identifiable, Sendable {
    case off = 0, three = 3, five = 5, ten = 10
    var id: Self { self }

    var title: String {
        switch self {
        case .off: return "Off"
        case .three: return "3s"
        case .five: return "5s"
        case .ten: return "10s"
        }
    }
}

enum QuickAccessCorner: String, CaseIterable, Codable, Identifiable, Sendable {
    case bottomRight, bottomLeft
    var id: Self { self }

    var title: String {
        switch self {
        case .bottomRight: return "Bottom Right"
        case .bottomLeft: return "Bottom Left"
        }
    }
}

enum LinkExpiration: String, CaseIterable, Codable, Identifiable, Sendable {
    case oneHour = "1h"
    case twelveHours = "12h"
    case oneDay = "24h"
    case threeDays = "72h"
    var id: Self { self }

    var title: String {
        switch self {
        case .oneHour: return "1 Hour"
        case .twelveHours: return "12 Hours"
        case .oneDay: return "24 Hours"
        case .threeDays: return "72 Hours"
        }
    }
}

enum CropAspectRatio: String, CaseIterable, Codable, Identifiable, Sendable {
    case free, wide16x9, classic4x3, square1x1
    var id: Self { self }

    var title: String {
        switch self {
        case .free: return "Free"
        case .wide16x9: return "16:9"
        case .classic4x3: return "4:3"
        case .square1x1: return "1:1"
        }
    }

    var ratio: CGFloat? {
        switch self {
        case .free: return nil
        case .wide16x9: return 16.0 / 9.0
        case .classic4x3: return 4.0 / 3.0
        case .square1x1: return 1.0
        }
    }
}

enum EditorSettingsGroup: String, CaseIterable, Identifiable {
    case actionStrip = "Action Strip"
    case markupTools = "Markup Tools"
    case toolEffects = "Spotlight & Blur"
    var id: Self { self }
}


struct FunctionConfig: Codable, Equatable, Sendable {
    var enabledTools: [MarkTool]
    var enabledActions: [ToolbarActionItem]
    var primaryAction: PrimaryEditorAction
    var autoDetectSnip: Bool
    var includeCursor: Bool
    var windowShadow: Bool
    var hideDesktopIcons: Bool
    var cleanWallpaper: Bool
    var quickAccessOverlay: Bool
    var quickAccessCorner: QuickAccessCorner
    var captureDelay: CaptureDelay
    var downscaleTo1x: Bool
    var copyOnSave: Bool
    var captureSound: Bool
    var showSelectionSize: Bool
    var showCrosshair: Bool
    var showMagnifier: Bool
    var menuBarClick: MenuBarClickAction
    var menuBarRightClick: MenuBarRightClickAction
    var menuBarShowCapture: Bool
    var menuBarShowOptions: Bool
    var menuBarShowRecent: Bool
    var menuBarRecentLimit: Int
    var menuBarShowSubtitle: Bool
    var menuBarShowHeaderActions: Bool
    var menuBarCaptureItems: [MenuBarCaptureItem]
    var exportQuality: ExportQuality
    var linkExpiration: LinkExpiration
    var customUploadURL: String
    var menuBarOnly: Bool
    var launchInBackground: Bool
    var historyLimit: Int
    var filenamePrefix: String
    var spotlightShape: RegionShape
    var spotlightStrength: CGFloat
    var spotlightSoftBackdrop: Bool
    var spotlightTintedBorder: Bool
    var blurShape: RegionShape
    var blurStrength: CGFloat
    var blurFrosted: Bool

    static let `default` = FunctionConfig(
        enabledTools: MarkTool.allCases,
        enabledActions: [.undo, .redo, .pin, .ocr, .backdrop, .share, .save, .copy],
        primaryAction: .copy,
        autoDetectSnip: true,
        includeCursor: false,
        windowShadow: false,
        hideDesktopIcons: false,
        cleanWallpaper: false,
        quickAccessOverlay: false,
        quickAccessCorner: .bottomRight,
        captureDelay: .off,
        downscaleTo1x: false,
        copyOnSave: false,
        captureSound: false,
        showSelectionSize: true,
        showCrosshair: true,
        showMagnifier: true,
        menuBarClick: .menu,
        menuBarRightClick: .menu,
        menuBarShowCapture: true,
        menuBarShowOptions: false,
        menuBarShowRecent: true,
        menuBarRecentLimit: 3,
        menuBarShowSubtitle: true,
        menuBarShowHeaderActions: true,
        menuBarCaptureItems: MenuBarCaptureItem.defaultItems,
        exportQuality: .best,
        linkExpiration: .oneHour,
        customUploadURL: "",
        menuBarOnly: true,
        launchInBackground: true,
        historyLimit: 30,
        filenamePrefix: "Stillframe",
        spotlightShape: .roundedRect,
        spotlightStrength: 4,
        spotlightSoftBackdrop: true,
        spotlightTintedBorder: false,
        blurShape: .roundedRect,
        blurStrength: 4,
        blurFrosted: false
    )

    init(
        enabledTools: [MarkTool],
        enabledActions: [ToolbarActionItem],
        primaryAction: PrimaryEditorAction,
        autoDetectSnip: Bool,
        includeCursor: Bool,
        windowShadow: Bool,
        hideDesktopIcons: Bool = false,
        cleanWallpaper: Bool = false,
        quickAccessOverlay: Bool = false,
        quickAccessCorner: QuickAccessCorner = .bottomRight,
        captureDelay: CaptureDelay = .off,
        downscaleTo1x: Bool,
        copyOnSave: Bool,
        captureSound: Bool,
        showSelectionSize: Bool,
        showCrosshair: Bool,
        showMagnifier: Bool = true,
        menuBarClick: MenuBarClickAction,
        menuBarRightClick: MenuBarRightClickAction,
        menuBarShowCapture: Bool = true,
        menuBarShowOptions: Bool = false,
        menuBarShowRecent: Bool = true,
        menuBarRecentLimit: Int = 3,
        menuBarShowSubtitle: Bool = true,
        menuBarShowHeaderActions: Bool = true,
        menuBarCaptureItems: [MenuBarCaptureItem] = MenuBarCaptureItem.defaultItems,
        exportQuality: ExportQuality,
        linkExpiration: LinkExpiration = .oneHour,
        customUploadURL: String = "",
        menuBarOnly: Bool,
        launchInBackground: Bool,
        historyLimit: Int,
        filenamePrefix: String,
        spotlightShape: RegionShape = .roundedRect,
        spotlightStrength: CGFloat = 4,
        spotlightSoftBackdrop: Bool = true,
        spotlightTintedBorder: Bool = false,
        blurShape: RegionShape = .roundedRect,
        blurStrength: CGFloat = 4,
        blurFrosted: Bool = false
    ) {
        self.enabledTools = enabledTools
        self.enabledActions = enabledActions
        self.primaryAction = primaryAction
        self.autoDetectSnip = autoDetectSnip
        self.includeCursor = includeCursor
        self.windowShadow = windowShadow
        self.hideDesktopIcons = hideDesktopIcons
        self.cleanWallpaper = cleanWallpaper
        self.quickAccessOverlay = quickAccessOverlay
        self.quickAccessCorner = quickAccessCorner
        self.captureDelay = captureDelay
        self.downscaleTo1x = downscaleTo1x
        self.copyOnSave = copyOnSave
        self.captureSound = captureSound
        self.showSelectionSize = showSelectionSize
        self.showCrosshair = showCrosshair
        self.showMagnifier = showMagnifier
        self.menuBarClick = menuBarClick
        self.menuBarRightClick = menuBarRightClick
        self.menuBarShowCapture = menuBarShowCapture
        self.menuBarShowOptions = menuBarShowOptions
        self.menuBarShowRecent = menuBarShowRecent
        self.menuBarRecentLimit = menuBarRecentLimit
        self.menuBarShowSubtitle = menuBarShowSubtitle
        self.menuBarShowHeaderActions = menuBarShowHeaderActions
        self.menuBarCaptureItems = menuBarCaptureItems
        self.exportQuality = exportQuality
        self.linkExpiration = linkExpiration
        self.customUploadURL = customUploadURL
        self.menuBarOnly = menuBarOnly
        self.launchInBackground = launchInBackground
        self.historyLimit = historyLimit
        self.filenamePrefix = filenamePrefix
        self.spotlightShape = spotlightShape
        self.spotlightStrength = spotlightStrength
        self.spotlightSoftBackdrop = spotlightSoftBackdrop
        self.spotlightTintedBorder = spotlightTintedBorder
        self.blurShape = blurShape
        self.blurStrength = blurStrength
        self.blurFrosted = blurFrosted
    }

    private struct LossyElement<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws {
            value = try? decoder.singleValueContainer().decode(T.self)
        }
    }

    private static func decodeLossyArray<K: CodingKey, T: RawRepresentable & Decodable & Hashable>(
        _ type: T.Type,
        from container: KeyedDecodingContainer<K>,
        forKey key: K,
        fallback: [T]
    ) -> [T] where T.RawValue == String {
        guard let rawItems = try? container.decodeIfPresent([LossyElement<T>].self, forKey: key) else {
            return fallback
        }
        var seen: Set<T> = []
        return rawItems.compactMap(\.value).filter { seen.insert($0).inserted }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        let decodedTools = Self.decodeLossyArray(MarkTool.self, from: c, forKey: .enabledTools, fallback: d.enabledTools)
        enabledTools = decodedTools.contains(.select) ? decodedTools : [.select] + decodedTools
        let decodedActions = Self.decodeLossyArray(ToolbarActionItem.self, from: c, forKey: .enabledActions, fallback: d.enabledActions)
        let decodedPrimary = (try? c.decodeIfPresent(PrimaryEditorAction.self, forKey: .primaryAction)) ?? d.primaryAction
        primaryAction = decodedPrimary
        enabledActions = Self.sanitizedActions(decodedActions, primary: decodedPrimary)
        autoDetectSnip = (try? c.decodeIfPresent(Bool.self, forKey: .autoDetectSnip)) ?? d.autoDetectSnip
        includeCursor = (try? c.decodeIfPresent(Bool.self, forKey: .includeCursor)) ?? d.includeCursor
        windowShadow = (try? c.decodeIfPresent(Bool.self, forKey: .windowShadow)) ?? d.windowShadow
        hideDesktopIcons = (try? c.decodeIfPresent(Bool.self, forKey: .hideDesktopIcons)) ?? d.hideDesktopIcons
        cleanWallpaper = (try? c.decodeIfPresent(Bool.self, forKey: .cleanWallpaper)) ?? d.cleanWallpaper
        quickAccessOverlay = (try? c.decodeIfPresent(Bool.self, forKey: .quickAccessOverlay)) ?? d.quickAccessOverlay
        quickAccessCorner = (try? c.decodeIfPresent(QuickAccessCorner.self, forKey: .quickAccessCorner)) ?? d.quickAccessCorner
        captureDelay = (try? c.decodeIfPresent(CaptureDelay.self, forKey: .captureDelay)) ?? d.captureDelay
        downscaleTo1x = (try? c.decodeIfPresent(Bool.self, forKey: .downscaleTo1x)) ?? d.downscaleTo1x
        copyOnSave = (try? c.decodeIfPresent(Bool.self, forKey: .copyOnSave)) ?? d.copyOnSave
        captureSound = (try? c.decodeIfPresent(Bool.self, forKey: .captureSound)) ?? d.captureSound
        showSelectionSize = (try? c.decodeIfPresent(Bool.self, forKey: .showSelectionSize)) ?? d.showSelectionSize
        showCrosshair = (try? c.decodeIfPresent(Bool.self, forKey: .showCrosshair)) ?? d.showCrosshair
        showMagnifier = (try? c.decodeIfPresent(Bool.self, forKey: .showMagnifier)) ?? d.showMagnifier
        menuBarClick = (try? c.decodeIfPresent(MenuBarClickAction.self, forKey: .menuBarClick)) ?? d.menuBarClick
        menuBarRightClick = (try? c.decodeIfPresent(MenuBarRightClickAction.self, forKey: .menuBarRightClick)) ?? d.menuBarRightClick
        menuBarShowCapture = (try? c.decodeIfPresent(Bool.self, forKey: .menuBarShowCapture)) ?? d.menuBarShowCapture
        menuBarShowOptions = (try? c.decodeIfPresent(Bool.self, forKey: .menuBarShowOptions)) ?? d.menuBarShowOptions
        menuBarShowRecent = (try? c.decodeIfPresent(Bool.self, forKey: .menuBarShowRecent)) ?? d.menuBarShowRecent
        let decodedRecent = (try? c.decodeIfPresent(Int.self, forKey: .menuBarRecentLimit)) ?? d.menuBarRecentLimit
        menuBarRecentLimit = min(max(1, decodedRecent), 12)
        menuBarShowSubtitle = (try? c.decodeIfPresent(Bool.self, forKey: .menuBarShowSubtitle)) ?? d.menuBarShowSubtitle
        menuBarShowHeaderActions = (try? c.decodeIfPresent(Bool.self, forKey: .menuBarShowHeaderActions)) ?? d.menuBarShowHeaderActions
        let decodedCaptureItems = Self.decodeLossyArray(MenuBarCaptureItem.self, from: c, forKey: .menuBarCaptureItems, fallback: d.menuBarCaptureItems)
        menuBarCaptureItems = Self.normalizeMenuBarCaptureItems(decodedCaptureItems)
        exportQuality = (try? c.decodeIfPresent(ExportQuality.self, forKey: .exportQuality)) ?? d.exportQuality
        linkExpiration = (try? c.decodeIfPresent(LinkExpiration.self, forKey: .linkExpiration)) ?? d.linkExpiration
        customUploadURL = (try? c.decodeIfPresent(String.self, forKey: .customUploadURL)) ?? d.customUploadURL
        menuBarOnly = (try? c.decodeIfPresent(Bool.self, forKey: .menuBarOnly)) ?? d.menuBarOnly
        launchInBackground = (try? c.decodeIfPresent(Bool.self, forKey: .launchInBackground)) ?? d.launchInBackground
        let decodedHistory = (try? c.decodeIfPresent(Int.self, forKey: .historyLimit)) ?? d.historyLimit
        historyLimit = min(max(1, decodedHistory), 200)
        filenamePrefix = (try? c.decodeIfPresent(String.self, forKey: .filenamePrefix)) ?? d.filenamePrefix
        spotlightShape = (try? c.decodeIfPresent(RegionShape.self, forKey: .spotlightShape)) ?? d.spotlightShape
        let decodedSpotStrength = (try? c.decodeIfPresent(CGFloat.self, forKey: .spotlightStrength)) ?? d.spotlightStrength
        spotlightStrength = min(max(1, decodedSpotStrength), 24)
        spotlightSoftBackdrop = (try? c.decodeIfPresent(Bool.self, forKey: .spotlightSoftBackdrop)) ?? d.spotlightSoftBackdrop
        spotlightTintedBorder = (try? c.decodeIfPresent(Bool.self, forKey: .spotlightTintedBorder)) ?? d.spotlightTintedBorder
        blurShape = (try? c.decodeIfPresent(RegionShape.self, forKey: .blurShape)) ?? d.blurShape
        let decodedBlurStrength = (try? c.decodeIfPresent(CGFloat.self, forKey: .blurStrength)) ?? d.blurStrength
        blurStrength = min(max(1, decodedBlurStrength), 24)
        blurFrosted = (try? c.decodeIfPresent(Bool.self, forKey: .blurFrosted)) ?? d.blurFrosted
    }

    static func normalizeMenuBarCaptureItems(_ items: [MenuBarCaptureItem]) -> [MenuBarCaptureItem] {
        var seen: Set<MenuBarCaptureItem> = []
        let normalized = items.map(\.normalized).filter { seen.insert($0).inserted }
        return normalized.isEmpty ? MenuBarCaptureItem.defaultItems : normalized
    }

    mutating func toggleMenuBarCaptureItem(_ item: MenuBarCaptureItem) {
        let target = item.normalized
        var current = Self.normalizeMenuBarCaptureItems(menuBarCaptureItems)
        if current.contains(target) {
            guard current.count > 1 else { return }
            current.removeAll { $0 == target }
            menuBarCaptureItems = current
        } else {
            let nextSet = Set(current).union([target])
            menuBarCaptureItems = MenuBarCaptureItem.visibleCases.filter { nextSet.contains($0) }
        }
    }

    mutating func toggleTool(_ tool: MarkTool) {
        guard tool != .select else { return }
        if let idx = enabledTools.firstIndex(of: tool) {
            enabledTools.remove(at: idx)
        } else {
            enabledTools.append(tool)
        }
    }

    mutating func moveTool(_ tool: MarkTool, offset: Int) {
        guard let idx = enabledTools.firstIndex(of: tool) else { return }
        let target = idx + offset
        guard enabledTools.indices.contains(target), enabledTools[target] != .select else { return }
        enabledTools.swapAt(idx, target)
    }

    mutating func moveTool(_ tool: MarkTool, to destination: MarkTool) {
        guard tool != .select, destination != .select, tool != destination,
              let from = enabledTools.firstIndex(of: tool),
              let to = enabledTools.firstIndex(of: destination) else { return }
        let moved = enabledTools.remove(at: from)
        enabledTools.insert(moved, at: to)
    }

    mutating func toggleAction(_ item: ToolbarActionItem) {
        guard item != primaryAction.toolbarItem else { return }
        if let idx = enabledActions.firstIndex(of: item) {
            enabledActions.remove(at: idx)
        } else {
            enabledActions.append(item)
        }
    }

    mutating func setPrimaryAction(_ action: PrimaryEditorAction) {
        primaryAction = action
        enabledActions = Self.sanitizedActions(enabledActions, primary: action)
    }

    static func sanitizedActions(_ raw: [ToolbarActionItem], primary: PrimaryEditorAction) -> [ToolbarActionItem] {
        let allowed = Set(ToolbarActionItem.editableCases).union([primary.toolbarItem])
        var seen: Set<ToolbarActionItem> = []
        var filtered = raw.filter { allowed.contains($0) && seen.insert($0).inserted }
        if !filtered.contains(primary.toolbarItem) {
            filtered.append(primary.toolbarItem)
        }
        return filtered
    }

    mutating func moveAction(_ item: ToolbarActionItem, offset: Int) {
        enabledActions = Self.sanitizedActions(enabledActions, primary: primaryAction)
        guard let idx = enabledActions.firstIndex(of: item) else { return }
        let target = idx + offset
        guard enabledActions.indices.contains(target) else { return }
        enabledActions.swapAt(idx, target)
    }

    mutating func moveAction(_ item: ToolbarActionItem, to destination: ToolbarActionItem) {
        enabledActions = Self.sanitizedActions(enabledActions, primary: primaryAction)
        guard item != destination,
              let from = enabledActions.firstIndex(of: item),
              let to = enabledActions.firstIndex(of: destination) else { return }
        let moved = enabledActions.remove(at: from)
        enabledActions.insert(moved, at: to)
    }
}
