import AppKit
import ServiceManagement

enum CaptureMode: String, CaseIterable, Identifiable, Sendable {
    case area, window, display
    var id: Self { self }
    var title: String {
        switch self {
        case .area: return "Area"
        case .window: return "Window"
        case .display: return "Screen"
        }
    }
    var symbol: String {
        switch self {
        case .area: return "viewfinder"
        case .window: return "macwindow"
        case .display: return "display"
        }
    }
    var shortcutAction: ShortcutAction {
        switch self {
        case .area: return .captureArea
        case .window: return .captureWindow
        case .display: return .captureScreen
        }
    }
}

enum StudioPage: String, CaseIterable, Identifiable, Sendable {
    case screenshot, record
    var id: Self { self }
    var title: String { self == .screenshot ? "Screenshot" : "Screen Record" }
    var symbol: String { self == .screenshot ? "camera" : "record.circle" }
}

struct SavedCapture: Codable, Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    let width: Int
    let height: Int
    var id: URL { url }
    var title: String { url.deletingPathExtension().lastPathComponent }
}

struct SavedCaptureArea: Codable, Equatable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let displayID: UInt32?

    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// Observable application preferences, capture history, and transient UI status.
@MainActor final class StudioState: ObservableObject {
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    let defaults: UserDefaults
    @Published var settingsPane: SettingsPane = .general
    @Published var editorGroup: EditorSettingsGroup = .actionStrip
    @Published var shortcutGroup: ShortcutGroup = .global
    @Published var showingHistory = false
    @Published var page: StudioPage = .screenshot {
        didSet { showingHistory = false }
    }
    @Published var mode: CaptureMode { didSet { guard mode != oldValue else { return }; defaults.set(mode.rawValue, forKey: "captureMode") } }
    @Published var format: ExportFormat { didSet { guard format != oldValue else { return }; defaults.set(format.rawValue, forKey: "format") } }
    @Published var recording: RecordingConfig { didSet { guard recording != oldValue else { return }; persist(recording, key: "recordingConfig") } }
    @Published var recordingFormat: RecordingExportFormat { didSet { guard recordingFormat != oldValue else { return }; defaults.set(recordingFormat.rawValue, forKey: "recordingFormat") } }
    @Published var recordingResolution: RecordingResolutionPreset { didSet { guard recordingResolution != oldValue else { return }; defaults.set(recordingResolution.rawValue, forKey: "recordingResolution") } }
    @Published var folder: URL { didSet { guard folder != oldValue else { return }; defaults.set(folder.path, forKey: "folder") } }
    @Published var shortcuts: ShortcutConfig { didSet { guard shortcuts != oldValue else { return }; persist(shortcuts, key: "shortcutsConfig") } }
    @Published var functions: FunctionConfig {
        didSet {
            guard functions != oldValue else { return }
            persist(functions, key: "functionsConfig")
            if functions.historyLimit != oldValue.historyLimit, trimHistory() {
                persist(saved, key: "saved")
            }
        }
    }
    @Published private(set) var saved: [SavedCapture]
    @Published private(set) var savedRecordings: [SavedRecording]
    @Published var lastCaptureArea: SavedCaptureArea? { didSet { guard lastCaptureArea != oldValue else { return }; persistOptional(lastCaptureArea, key: "lastCaptureArea") } }
    @Published var message: String?
    @Published var working = false
    @Published var hasAccess = false
    @Published var launchAtLogin = false

    static var defaultFolder: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        return pictures.appendingPathComponent("Stillframe", isDirectory: true)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = CaptureMode(rawValue: defaults.string(forKey: "captureMode") ?? "") ?? .area
        format = ExportFormat(rawValue: defaults.string(forKey: "format") ?? "") ?? .png
        recording = defaults.data(forKey: "recordingConfig").flatMap {
            try? Self.decoder.decode(RecordingConfig.self, from: $0)
        } ?? RecordingConfig()
        recordingFormat = RecordingExportFormat(rawValue: defaults.string(forKey: "recordingFormat") ?? "") ?? .mp4
        recordingResolution = RecordingResolutionPreset(rawValue: defaults.string(forKey: "recordingResolution") ?? "") ?? .source
        folder = defaults.string(forKey: "folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? Self.defaultFolder
        shortcuts = defaults.data(forKey: "shortcutsConfig").flatMap {
            try? Self.decoder.decode(ShortcutConfig.self, from: $0)
        } ?? .default
        functions = defaults.data(forKey: "functionsConfig").flatMap {
            try? Self.decoder.decode(FunctionConfig.self, from: $0)
        } ?? .default
        saved = defaults.data(forKey: "saved").flatMap {
            try? Self.decoder.decode([SavedCapture].self, from: $0)
        } ?? []
        savedRecordings = defaults.data(forKey: "savedRecordings").flatMap {
            try? Self.decoder.decode([SavedRecording].self, from: $0)
        } ?? []
        lastCaptureArea = defaults.data(forKey: "lastCaptureArea").flatMap {
            try? Self.decoder.decode(SavedCaptureArea.self, from: $0)
        }
        launchAtLogin = Self.canManageLoginItem && SMAppService.mainApp.status == .enabled
        _ = trimHistory()
    }

    func rememberArea(_ rect: CGRect, displayID: CGDirectDisplayID?) {
        guard !rect.isNull, !rect.isInfinite,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width.isFinite, rect.height.isFinite else { return }
        let clean = rect.integral
        guard clean.width >= 2, clean.height >= 2 else { return }
        lastCaptureArea = SavedCaptureArea(
            x: clean.minX,
            y: clean.minY,
            width: clean.width,
            height: clean.height,
            displayID: displayID
        )
    }

    static var canManageLoginItem: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard Self.canManageLoginItem else { launchAtLogin = false; return }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    func record(_ url: URL, image: CGImage) {
        let normalized = url.standardizedFileURL
        var updated = saved.filter { $0.url.standardizedFileURL != normalized }
        updated.insert(.init(url: normalized, date: Date(), width: image.width, height: image.height), at: 0)
        saved = Array(updated.prefix(max(1, functions.historyLimit)))
        persist(saved, key: "saved")
    }

    func forget(_ capture: SavedCapture) {
        saved.removeAll { $0.id == capture.id }
        ThumbnailCache.shared.remove(for: capture)
        persist(saved, key: "saved")
    }

    @discardableResult
    func delete(_ capture: SavedCapture,
                trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> Bool {
        let existed = FileManager.default.fileExists(atPath: capture.url.path)
        if existed {
            try trash(capture.url)
        }
        forget(capture)
        return existed
    }

    func clearHistory() {
        saved.removeAll()
        ThumbnailCache.shared.clear()
        persist(saved, key: "saved")
    }

    func pruneMissingFiles() {
        let valid = saved.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        if valid.count != saved.count {
            saved = valid
            persist(saved, key: "saved")
        }
        let validRec = savedRecordings.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        if validRec.count != savedRecordings.count {
            savedRecordings = validRec
            persist(savedRecordings, key: "savedRecordings")
        }
    }

    func recordRecording(_ project: RecordingProject, url: URL) {
        let normalized = url.standardizedFileURL
        var updated = savedRecordings.filter { $0.url.standardizedFileURL != normalized }
        updated.insert(
            SavedRecording(
                url: normalized,
                date: project.createdAt,
                duration: project.duration,
                width: project.width,
                height: project.height
            ),
            at: 0
        )
        savedRecordings = Array(updated.prefix(max(1, functions.historyLimit)))
        persist(savedRecordings, key: "savedRecordings")
    }

    func forgetRecording(_ rec: SavedRecording) {
        savedRecordings.removeAll { $0.id == rec.id }
        persist(savedRecordings, key: "savedRecordings")
    }

    func clearRecordings() {
        savedRecordings.removeAll()
        persist(savedRecordings, key: "savedRecordings")
    }

    func resetShortcuts() { shortcuts = .default }
    func resetFunctions() { functions = .default }

    func resetMenuBar() {
        var next = functions
        next.menuBarShowCapture = FunctionConfig.default.menuBarShowCapture
        next.menuBarShowOptions = FunctionConfig.default.menuBarShowOptions
        next.menuBarShowRecent = FunctionConfig.default.menuBarShowRecent
        next.menuBarRecentLimit = FunctionConfig.default.menuBarRecentLimit
        next.menuBarShowSubtitle = FunctionConfig.default.menuBarShowSubtitle
        next.menuBarShowHeaderActions = FunctionConfig.default.menuBarShowHeaderActions
        next.menuBarCaptureItems = FunctionConfig.default.menuBarCaptureItems
        functions = next
    }

    func resetCapture() {
        mode = .area
        var next = functions
        next.captureDelay = FunctionConfig.default.captureDelay
        next.autoDetectSnip = FunctionConfig.default.autoDetectSnip
        next.includeCursor = FunctionConfig.default.includeCursor
        next.windowShadow = FunctionConfig.default.windowShadow
        next.hideDesktopIcons = FunctionConfig.default.hideDesktopIcons
        next.cleanWallpaper = FunctionConfig.default.cleanWallpaper
        next.quickAccessOverlay = FunctionConfig.default.quickAccessOverlay
        next.quickAccessCorner = FunctionConfig.default.quickAccessCorner
        next.captureSound = FunctionConfig.default.captureSound
        next.showSelectionSize = FunctionConfig.default.showSelectionSize
        next.showCrosshair = FunctionConfig.default.showCrosshair
        next.showMagnifier = FunctionConfig.default.showMagnifier
        functions = next
    }

    func resetExport() {
        format = .png
        folder = Self.defaultFolder
        var next = functions
        next.exportQuality = FunctionConfig.default.exportQuality
        next.filenamePrefix = FunctionConfig.default.filenamePrefix
        next.linkExpiration = FunctionConfig.default.linkExpiration
        next.customUploadURL = FunctionConfig.default.customUploadURL
        next.downscaleTo1x = FunctionConfig.default.downscaleTo1x
        next.copyOnSave = FunctionConfig.default.copyOnSave
        functions = next
    }

    func resetEditor() {
        var next = functions
        next.enabledActions = FunctionConfig.default.enabledActions
        next.enabledTools = FunctionConfig.default.enabledTools
        next.primaryAction = FunctionConfig.default.primaryAction
        next.spotlightShape = FunctionConfig.default.spotlightShape
        next.spotlightStrength = FunctionConfig.default.spotlightStrength
        next.spotlightSoftBackdrop = FunctionConfig.default.spotlightSoftBackdrop
        next.spotlightTintedBorder = FunctionConfig.default.spotlightTintedBorder
        next.blurShape = FunctionConfig.default.blurShape
        next.blurStrength = FunctionConfig.default.blurStrength
        next.blurFrosted = FunctionConfig.default.blurFrosted
        functions = next
        defaults.removeObject(forKey: "strokeWidth")
        defaults.removeObject(forKey: "inkRGB")
    }

    func resetRecording() {
        recording = RecordingConfig()
        recordingFormat = .mp4
        recordingResolution = .source
    }

    func resetAllPreferences() {
        mode = .area
        format = .png
        resetRecording()
        folder = Self.defaultFolder
        functions = .default
        shortcuts = .default
        defaults.removeObject(forKey: "strokeWidth")
        defaults.removeObject(forKey: "inkRGB")
    }

    private func trimHistory() -> Bool {
        let limit = max(1, functions.historyLimit)
        guard saved.count > limit else { return false }
        saved = Array(saved.prefix(limit))
        return true
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        guard let encoded = try? Self.encoder.encode(value) else { return }
        defaults.set(encoded, forKey: key)
    }

    private func persistOptional<T: Encodable>(_ value: T?, key: String) {
        guard let value else {
            defaults.removeObject(forKey: key)
            return
        }
        persist(value, key: key)
    }
}
