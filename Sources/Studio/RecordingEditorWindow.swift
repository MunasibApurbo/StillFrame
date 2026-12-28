import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Recording Editor Window (Native Recordly-style Studio)

final class RecordingEditorWindow: NSWindow {
    nonisolated(unsafe) private var glassObserver: NSObjectProtocol?
    let viewModel: RecordingEditorViewModel

    init(project: RecordingProject, app: AppController) {
        let scr = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(1180, scr.width - 60)
        let h = min(760, scr.height - 60)
        let vm = RecordingEditorViewModel(project: project, app: app)
        self.viewModel = vm
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = project.title
        isReleasedWhenClosed = false
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        titlebarSeparatorStyle = .none
        toolbarStyle = .unified
        toolbar = NSToolbar(identifier: "StillframeRecordEditorToolbar")
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        let hosting = NSHostingController(rootView: RecordingEditorView(vm: vm))
        hosting.sizingOptions = []
        contentViewController = hosting
        setContentSize(NSSize(width: w, height: h))
        contentMinSize = NSSize(width: 920, height: 620)
        minSize = NSSize(width: 920, height: 620)
        applyConfiguredAppearance(to: self)
        center()

        glassObserver = NotificationCenter.default.addObserver(
            forName: GlassKeys.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                applyConfiguredAppearance(to: self)
            }
        }
    }

    private var isDarkAppearanceNow: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleEditorKeyEvent(event, isEquivalent: true) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleEditorKeyEvent(event, isEquivalent: false) {
            return
        }
        super.sendEvent(event)
    }

    private func handleEditorKeyEvent(_ event: NSEvent, isEquivalent: Bool) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Escape: close Export sheet if open, else deselect segment, else close window.
        if keyCode == 53, flags.intersection([.command, .control, .option, .shift]).isEmpty {
            if attachedSheet != nil || viewModel.showExportSheet {
                if !viewModel.exporting { viewModel.showExportSheet = false }
                return true
            }
            if viewModel.selectedZoomID != nil || viewModel.selectedSpeedID != nil {
                viewModel.selectedZoomID = nil
                viewModel.selectedSpeedID = nil
                return true
            }
            performClose(nil)
            return true
        }

        // Ignore editing shortcuts while typing in text fields, sheets, or full-screen modal prompts.
        guard attachedSheet == nil, !viewModel.showExportSheet, !(firstResponder is NSTextView) else {
            return false
        }

        // Command shortcuts (handled in performKeyEquivalent / keyDown).
        if flags.contains(.command), !flags.contains(.control), !flags.contains(.option) {
            if chars == "z" {
                if flags.contains(.shift) {
                    viewModel.redo()
                } else {
                    viewModel.undo()
                }
                return true
            }
            if chars == "s", !flags.contains(.shift) {
                viewModel.saveProject()
                viewModel.app.notice("Saved")
                return true
            }
            if chars == "e", !flags.contains(.shift) {
                viewModel.openExportSheet()
                return true
            }
            return false
        }

        // Non-command transport & timeline shortcuts run on keyDown (skip duplicate pass in performKeyEquivalent).
        guard !isEquivalent, !flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else {
            return false
        }

        switch keyCode {
        case 49: // Space
            viewModel.togglePlayback(isDark: isDarkAppearanceNow)
            return true
        case 123: // Left arrow
            viewModel.stepPlayhead(by: flags.contains(.shift) ? -1.0 : -0.1, isDark: isDarkAppearanceNow)
            return true
        case 124: // Right arrow
            viewModel.stepPlayhead(by: flags.contains(.shift) ? 1.0 : 0.1, isDark: isDarkAppearanceNow)
            return true
        case 51, 117: // Delete / Forward Delete
            if viewModel.deleteSelectedSegment() { return true }
            return false
        default:
            break
        }

        guard !flags.contains(.shift) else { return false }
        switch chars {
        case "i":
            viewModel.setTrimInAtPlayhead()
            return true
        case "o":
            viewModel.setTrimOutAtPlayhead()
            return true
        case "z":
            viewModel.addZoomAtPlayhead()
            return true
        case "s":
            viewModel.addSpeedAtPlayhead(rate: 2.0)
            return true
        default:
            return false
        }
    }

    deinit {
        if let glassObserver { NotificationCenter.default.removeObserver(glassObserver) }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case frame = "Frame"
    case cursor = "Cursor"
    case audio = "Audio"
    case webcam = "Cam"
    var id: Self { self }
}

@MainActor final class RecordingEditorViewModel: ObservableObject {
    @Published var project: RecordingProject
    @Published var playhead: Double = 0
    @Published var isPlaying = false
    @Published var previewImage: CGImage?
    @Published var selectedZoomID: UUID?
    @Published var selectedSpeedID: UUID?
    @Published var inspectorTab: InspectorTab = .frame
    @Published var showExportSheet = false
    @Published var exportFormat: RecordingExportFormat = .mp4
    @Published var exportResolution: RecordingResolutionPreset = .p1080
    @Published var exportFPS: Int = 60
    @Published var exporting = false
    @Published var exportProgress: Double = 0
    @Published var exportError: String?

    let app: AppController
    private final class GeneratorBox: @unchecked Sendable {
        let screen: AVAssetImageGenerator?
        let webcam: AVAssetImageGenerator?
        init(screen: AVAssetImageGenerator?, webcam: AVAssetImageGenerator?) {
            self.screen = screen
            self.webcam = webcam
        }
    }

    private var screenGen: AVAssetImageGenerator?
    private var webcamGen: AVAssetImageGenerator?
    nonisolated(unsafe) private var playbackTimer: Timer?
    private var smoothedCache: [CursorSample] = []
    private var cachedSmoothing: Double = -1
    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.withLock { cancelled = true } }
        func reset() { lock.withLock { cancelled = false } }
        var isCancelled: Bool { lock.withLock { cancelled } }
    }

    private let cancelFlag = CancelFlag()
    private var renderTask: Task<Void, Never>?
    private var undoStack: [RecordingProject] = []
    private var redoStack: [RecordingProject] = []
    private static let maxUndoDepth = 40

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private func recordUndoSnapshot() {
        if undoStack.last != project {
            undoStack.append(project)
            if undoStack.count > Self.maxUndoDepth { undoStack.removeFirst() }
            redoStack.removeAll()
        }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        project = previous
        if let z = selectedZoomID, !project.zoomSegments.contains(where: { $0.id == z }) { selectedZoomID = nil }
        if let s = selectedSpeedID, !project.speedSegments.contains(where: { $0.id == s }) { selectedSpeedID = nil }
        saveProject()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        project = next
        if let z = selectedZoomID, !project.zoomSegments.contains(where: { $0.id == z }) { selectedZoomID = nil }
        if let s = selectedSpeedID, !project.speedSegments.contains(where: { $0.id == s }) { selectedSpeedID = nil }
        saveProject()
    }

    func stepPlayhead(by delta: Double, isDark: Bool) {
        pause()
        playhead = min(max(playhead + delta, 0), max(0.1, project.duration))
        refreshPreview(isDark: isDark)
    }

    func setTrimInAtPlayhead() {
        recordUndoSnapshot()
        project.trimStart = min(playhead, project.effectiveTrimEnd - 0.1)
        saveProject()
    }

    func setTrimOutAtPlayhead() {
        recordUndoSnapshot()
        project.trimEnd = max(playhead, project.effectiveTrimStart + 0.1)
        saveProject()
    }

    @discardableResult
    func deleteSelectedSegment() -> Bool {
        if let id = selectedZoomID {
            removeZoom(id)
            return true
        }
        if let id = selectedSpeedID {
            removeSpeed(id)
            return true
        }
        return false
    }

    func openExportSheet() {
        exportFPS = exportFormat == .gif ? 15 : 60
        showExportSheet = true
    }

    init(project: RecordingProject, app: AppController) {
        self.project = project
        self.app = app
        self.playhead = project.effectiveTrimStart
        self.exportFormat = app.state.recordingFormat
        self.exportResolution = app.state.recordingResolution
        self.exportFPS = app.state.recording.fps
        setupGenerators()
        refreshPreview(isDark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    private func setupGenerators() {
        if let url = project.screenURL {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 1280, height: 800)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.06, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.06, preferredTimescale: 600)
            screenGen = gen
        }
        if let url = project.webcamURL {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            gen.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            gen.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
            webcamGen = gen
        }
    }

    func smoothedSamples() -> [CursorSample] {
        if cachedSmoothing != project.cursor.smoothing {
            cachedSmoothing = project.cursor.smoothing
            smoothedCache = CursorMath.smoothedSamples(project.cursorSamples, amount: project.cursor.smoothing)
        }
        return smoothedCache
    }

    func refreshPreview(isDark: Bool) {
        guard let screenGen else { return }
        let snapProject = project
        let t = playhead
        let samples = smoothedSamples()
        let outSize = RecordingCompositor.outputSize(for: snapProject, resolution: .p720)
        let box = GeneratorBox(screen: screenGen, webcam: webcamGen)

        renderTask?.cancel()
        renderTask = Task.detached(priority: .userInitiated) { [weak self] in
            let cm = CMTime(seconds: t, preferredTimescale: 600)
            guard !Task.isCancelled,
                  let screenCG = try? await box.screen?.image(at: cm).image else { return }
            let camCG = try? await box.webcam?.image(at: cm).image
            guard !Task.isCancelled,
                  let composed = RecordingCompositor.renderFrame(
                    project: snapProject,
                    screenFrame: screenCG,
                    webcamFrame: camCG,
                    at: t,
                    outputSize: outSize,
                    smoothedSamples: samples,
                    isDark: isDark
                  ) else { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self?.previewImage = composed
            }
        }
    }

    func togglePlayback(isDark: Bool) {
        if isPlaying {
            pause()
        } else {
            isPlaying = true
            if playhead >= project.effectiveTrimEnd - 0.05 { playhead = project.effectiveTrimStart }
            let step = 1.0 / 24.0
            let timer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isPlaying else { return }
                    let rate = CursorMath.activeSpeedRate(at: self.playhead, segments: self.project.speedSegments)
                    let next = self.playhead + step * rate
                    if next >= self.project.effectiveTrimEnd {
                        self.playhead = self.project.effectiveTrimStart
                    } else {
                        self.playhead = next
                    }
                    self.refreshPreview(isDark: isDark)
                }
            }
            timer.tolerance = 0.008
            playbackTimer = timer
        }
    }

    func pause() {
        isPlaying = false
        playbackTimer?.invalidate()
        playbackTimer = nil
    }

    func addZoomAtPlayhead() {
        recordUndoSnapshot()
        let focus = CursorMath.samplePosition(in: smoothedSamples(), at: playhead) ?? CGPoint(x: 0.5, y: 0.5)
        let start = max(0, playhead - 0.2)
        let end = min(project.duration, start + 2.2)
        let seg = ZoomSegment(start: start, end: end, scale: 1.7, focusX: focus.x, focusY: focus.y, autoGenerated: false)
        project.zoomSegments.append(seg)
        project.zoomSegments.sort { $0.start < $1.start }
        selectedZoomID = seg.id
        selectedSpeedID = nil
        saveProject()
    }

    func suggestAutoZooms() {
        recordUndoSnapshot()
        project.zoomSegments = RecordingProject.suggestAutoZooms(from: project.cursorSamples, duration: project.duration)
        selectedZoomID = project.zoomSegments.first?.id
        selectedSpeedID = nil
        saveProject()
    }

    func removeZoom(_ id: UUID) {
        recordUndoSnapshot()
        project.zoomSegments.removeAll { $0.id == id }
        if selectedZoomID == id { selectedZoomID = nil }
        saveProject()
    }

    func addSpeedAtPlayhead(rate: Double = 2.0) {
        recordUndoSnapshot()
        let start = max(0, playhead)
        let end = min(project.duration, start + min(3.0, max(0.6, project.duration * 0.2)))
        let seg = SpeedSegment(start: start, end: end, rate: rate)
        project.speedSegments.append(seg)
        project.speedSegments.sort { $0.start < $1.start }
        selectedSpeedID = seg.id
        selectedZoomID = nil
        saveProject()
    }

    func removeSpeed(_ id: UUID) {
        recordUndoSnapshot()
        project.speedSegments.removeAll { $0.id == id }
        if selectedSpeedID == id { selectedSpeedID = nil }
        saveProject()
    }

    func resetFrame() {
        recordUndoSnapshot()
        project.frame = RecordingFrameStyle()
        saveProject()
    }

    func resetTrim() {
        recordUndoSnapshot()
        project.trimStart = 0
        project.trimEnd = project.duration
        saveProject()
    }

    var isTrimmed: Bool {
        project.effectiveTrimStart > 0.05 || project.effectiveTrimEnd < max(0.1, project.duration - 0.05)
    }

    var hasClicks: Bool {
        project.cursorSamples.contains(where: \.clicked)
    }

    func saveProject() {
        guard let url = project.bundleURL, url.pathExtension.lowercased() == "sfrec" else { return }
        try? RecordingProject.save(project, to: url)
    }

    func startExport(isDark: Bool) {
        pause()
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.directoryURL = app.state.folder
        panel.nameFieldStringValue = "\(project.title).\(exportFormat.ext)"
        panel.allowedContentTypes = exportFormat == .gif ? [.gif] : (exportFormat == .mov ? [.quickTimeMovie] : [.mpeg4Movie])
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        exporting = true
        exportProgress = 0
        exportError = nil
        cancelFlag.reset()
        let snap = project
        let fmt = exportFormat
        let res = exportResolution
        let fps = exportFormat == .gif ? min(24, max(10, exportFPS)) : exportFPS
        let flag = cancelFlag

        Task {
            do {
                try await RecordingCompositor.export(
                    project: snap,
                    to: dest,
                    format: fmt,
                    resolution: res,
                    fps: fps,
                    isDark: isDark,
                    progress: { [weak self = self] p in
                        Task { @MainActor [weak self] in self?.exportProgress = p }
                    },
                    isCancelled: {
                        flag.isCancelled
                    }
                )
                exporting = false
                showExportSheet = false
                app.notice("Exported \(dest.lastPathComponent)")
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            } catch is CancellationError {
                exporting = false
            } catch {
                exporting = false
                exportError = error.localizedDescription
            }
        }
    }

    func cancelExport() {
        cancelFlag.cancel()
    }

    deinit {
        playbackTimer?.invalidate()
        renderTask?.cancel()
    }
}

struct RecordingEditorView: View {
    @ObservedObject var vm: RecordingEditorViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(GlassKeys.style) private var glassStyle: GlassPreference = .glass

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            StudioWindowBackdrop().ignoresSafeArea()

            VStack(spacing: Space.s) {
                topBar

                HStack(spacing: Space.m) {
                    // Live composed preview canvas
                    previewCanvas
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Right Inspector
                    inspector
                        .frame(width: 292)
                        .frame(maxHeight: .infinity)
                }
                .padding(.horizontal, Space.l)

                // Interactive timeline
                timelinePanel
                    .frame(height: (vm.selectedZoomID != nil || vm.selectedSpeedID != nil) ? 176 : 148)
                    .padding(.horizontal, Space.l)
                    .padding(.bottom, Space.l)
                    .animation(Motion.swap, value: vm.selectedZoomID != nil || vm.selectedSpeedID != nil)
            }
            .ignoresSafeArea(.container, edges: .top)
            .foregroundStyle(glassStyle == .solid || reduceTransparency ? BrandSolid.ink(isDark: isDark) : .primary)
        }
        .frame(minWidth: 920, minHeight: 620)
        .studioAppearance()
        .onChange(of: vm.project) { _, _ in vm.refreshPreview(isDark: isDark) }
        .onChange(of: colorScheme) { _, _ in vm.refreshPreview(isDark: isDark) }
        .onDisappear { vm.pause() }
        .sheet(isPresented: $vm.showExportSheet) { exportSheet }
    }

    private var topBar: some View {
        HStack(spacing: Space.s) {
            Text(vm.project.title)
                .font(.studioBody.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, Space.toolbarLeading)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                GlassCircleButton(symbol: vm.isPlaying ? "pause.fill" : "play.fill", diameter: Hit.small, iconSize: 13) {
                    vm.togglePlayback(isDark: isDark)
                }
                .help("Play / Pause (Space)")
                Text(formatTime(vm.playhead))
                    .font(.studioMeta.monospacedDigit())
                    .foregroundStyle(GlassInk.secondary)
                    .frame(width: 44, alignment: .trailing)
                Text("/ \(formatTime(vm.project.duration))")
                    .font(.studioMeta.monospacedDigit())
                    .foregroundStyle(GlassInk.secondary.opacity(0.75))
            }
            .padding(.horizontal, 10)
            .frame(height: Hit.bar)
            .glassSurface(elevation: .low)

            HStack(spacing: Space.s) {
                Button("Save") {
                    vm.saveProject()
                    vm.app.notice("Saved")
                }
                .buttonStyle(.glassCapsule(size: .regular))
                .help("Save (⌘S)")

                Button("Export") {
                    vm.openExportSheet()
                }
                .buttonStyle(.glassCapsule(.prominent, size: .regular))
                .help("Export (⌘E)")
            }
            .padding(.trailing, Space.l)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: StudioView.barHeight)
    }

    private var previewCanvas: some View {
        ZStack {
            if let img = vm.previewImage {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Corner.control, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var inspector: some View {
        VStack(spacing: Space.s) {
            GlassSegmented(
                selection: $vm.inspectorTab,
                options: InspectorTab.allCases.map { ($0, $0.rawValue) },
                size: .small,
                fill: true
            )
            .padding(.horizontal, Space.m)
            .padding(.top, Space.m)

            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    switch vm.inspectorTab {
                    case .frame: frameInspector
                    case .cursor: cursorInspector
                    case .audio: audioInspector
                    case .webcam: webcamInspector
                    }
                }
                .padding(.horizontal, Space.m)
                .padding(.bottom, Space.m)
            }
            .scrollBounceBehavior(.basedOnSize)
            .overlayScrollThumb(top: 6, bottom: 10, trailing: 3)
        }
        .environment(\.insideGlassPanel, true)
        .glassPanel(cornerRadius: Corner.panel, elevation: .medium)
    }

    private static let solidSwatches = ["#20271E", "#181A1F", "#0E1116", "#F2F4EA", "#FFFFFF"]
    private static let clickSwatches = ["#EFF28B", "#FFFFFF", "#34C759", "#FF5A5F", "#38BDF8", "#F59E0B"]
    private static let speedRates: [Double] = [0.5, 1.0, 1.5, 2.0, 4.0]

    private func hexColorBinding(_ hex: Binding<String>) -> Binding<Color> {
        Binding(
            get: {
                Color(nsColor: NSColor(hexString: hex.wrappedValue) ?? .white)
            },
            set: { next in
                guard let srgb = NSColor(next).usingColorSpace(.sRGB) else { return }
                let r = Int((srgb.redComponent * 255).rounded())
                let g = Int((srgb.greenComponent * 255).rounded())
                let b = Int((srgb.blueComponent * 255).rounded())
                hex.wrappedValue = String(format: "#%02X%02X%02X", r, g, b)
            }
        )
    }

    private func swatchRow(_ hexes: [String], selection: Binding<String>, includePicker: Bool = true) -> some View {
        HStack(spacing: 6) {
            ForEach(hexes, id: \.self) { hex in
                let selected = selection.wrappedValue.caseInsensitiveCompare(hex) == .orderedSame
                Circle()
                    .fill(Color(nsColor: NSColor(hexString: hex) ?? .gray))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Circle()
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.24),
                                          lineWidth: selected ? 2 : 0.75)
                    )
                    .contentShape(Circle())
                    .onTapGesture { selection.wrappedValue = hex }
            }
            if includePicker {
                Spacer(minLength: 4)
                ColorPicker("", selection: hexColorBinding(selection), supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 24, height: 24)
            }
        }
        .padding(.vertical, 8)
    }

    private var frameInspector: some View {
        VStack(spacing: Space.m) {
            GroupedSection(title: "Background") {
                VStack(alignment: .leading, spacing: Space.s) {
                    GlassSegmented(
                        selection: $vm.project.frame.backgroundKind,
                        options: RecordingBackgroundKind.allCases.map { ($0, $0.title) },
                        fill: true
                    )
                }
                .padding(.vertical, 10)

                if vm.project.frame.backgroundKind == .gradient {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 6)], spacing: 6) {
                        ForEach(BackdropPreset.allCases) { p in
                            RoundedRectangle(cornerRadius: Corner.inner, style: .continuous)
                                .fill(LinearGradient(colors: p.colors.map(Color.init(cgColor:)), startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(height: 28)
                                .overlay(
                                    RoundedRectangle(cornerRadius: Corner.inner, style: .continuous)
                                        .strokeBorder(vm.project.frame.preset == p ? Color.accentColor : Color.primary.opacity(0.18),
                                                      lineWidth: vm.project.frame.preset == p ? 2 : 0.75)
                                )
                                .onTapGesture { vm.project.frame.preset = p }
                        }
                    }
                    .padding(.vertical, 10)
                } else if vm.project.frame.backgroundKind == .solid {
                    swatchRow(Self.solidSwatches, selection: $vm.project.frame.solidHex)
                }
            }

            GroupedSection(title: "Layout") {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Aspect").font(.studioBody)
                    GlassSegmented(
                        selection: $vm.project.frame.aspect,
                        options: BackdropAspect.allCases.map { ($0, $0.title) },
                        size: .small,
                        fill: true
                    )
                }
                .padding(.vertical, 8)
                sliderCardRow("Padding", value: $vm.project.frame.padding, range: 0...140, suffix: " px")
                sliderCardRow("Corners", value: $vm.project.frame.cornerRadius, range: 0...44, suffix: " px")
                sliderCardRow("Shadow", value: $vm.project.frame.shadow, range: 0...1, percent: true)
                if vm.project.frame.backgroundKind == .suite {
                    sliderCardRow("Blur", value: $vm.project.frame.blur, range: 0...24, suffix: " px")
                }
            }

            if vm.project.frame != RecordingFrameStyle() {
                HStack {
                    Button("Reset Frame") { vm.resetFrame() }
                        .buttonStyle(.glassCapsule(size: .small))
                    Spacer()
                }
            }
        }
    }

    private var cursorInspector: some View {
        VStack(spacing: Space.m) {
            GroupedSection(title: "Pointer") {
                SettingSwitchRow(title: "Show cursor", isOn: $vm.project.cursor.enabled)
                sliderCardRow("Size", value: $vm.project.cursor.scale, range: 0.6...2.2, percent: true)
                sliderCardRow("Smoothing", value: $vm.project.cursor.smoothing, range: 0...0.95, percent: true)
                SettingSwitchRow(title: "Keep size constant", isOn: $vm.project.cursor.keepSizeConstant)
                SettingSwitchRow(title: "Hide when idle", isOn: $vm.project.cursor.hideWhenIdle)
                SettingSwitchRow(title: "Loop cursor", isOn: $vm.project.cursor.loopCursor)
            }

            GroupedSection(title: "Clicks") {
                VStack(alignment: .leading, spacing: Space.s) {
                    GlassSegmented(
                        selection: $vm.project.cursor.clickEffect,
                        options: ClickEffectStyle.allCases.map { ($0, $0.title) },
                        fill: true
                    )
                }
                .padding(.vertical, 10)
                if vm.project.cursor.clickEffect != .none {
                    swatchRow(Self.clickSwatches, selection: $vm.project.cursor.clickColorHex)
                }
            }

            GroupedSection(title: "Auto-Zoom") {
                GroupedRow(label: "\(vm.project.zoomSegments.count) regions") {
                    Button("Suggest") { vm.suggestAutoZooms() }
                        .buttonStyle(.glassCapsule(.prominent, size: .small))
                        .disabled(!vm.hasClicks)
                }
                if let id = vm.selectedZoomID,
                   let idx = vm.project.zoomSegments.firstIndex(where: { $0.id == id }) {
                    sliderCardRow("Scale", value: $vm.project.zoomSegments[idx].scale, range: 1.2...3.0, suffix: "×")
                    GroupedRow(label: "Region") {
                        Button("Delete") { vm.removeZoom(id) }
                            .buttonStyle(.glassCapsule(.destructive, size: .small))
                    }
                }
            }
        }
    }

    private var audioInspector: some View {
        GroupedSection(title: "Mix") {
            SettingSwitchRow(title: "Mute all", isOn: $vm.project.audio.muted)
            sliderCardRow("System", value: $vm.project.audio.systemVolume, range: 0...1.5, percent: true)
            sliderCardRow("Microphone", value: $vm.project.audio.micVolume, range: 0...1.5, percent: true)
        }
    }

    private var webcamInspector: some View {
        GroupedSection(title: "Overlay") {
            SettingSwitchRow(title: "Show camera", isOn: $vm.project.webcam.enabled)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Shape").font(.studioBody)
                GlassSegmented(selection: $vm.project.webcam.shape, options: WebcamShape.allCases.map { ($0, $0.title) }, fill: true)
            }
            .padding(.vertical, 10)
            GroupedRow(label: "Corner") {
                PillMenuButton(
                    options: WebcamCorner.allCases,
                    selection: $vm.project.webcam.corner,
                    label: \.title,
                    width: 140
                )
            }
            sliderCardRow("Size", value: $vm.project.webcam.size, range: 0.12...0.34, percent: true)
            SettingSwitchRow(title: "Mirror", isOn: $vm.project.webcam.mirror)
        }
    }

    private func sliderCardRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String = "", percent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.studioDetail)
                Spacer()
                Text(percent ? "\(Int((value.wrappedValue * 100).rounded()))%"
                     : (suffix == "×" ? String(format: "%.2f×", value.wrappedValue) : "\(Int(value.wrappedValue.rounded()))\(suffix)"))
                    .font(.studioMeta.monospacedDigit())
                    .foregroundStyle(GlassInk.secondary)
            }
            GlassSlider(value: value, range: range, label: label, knobSize: 16, trackHeight: 5)
        }
        .padding(.vertical, 5)
    }

    // MARK: - Bottom Timeline

    private var timelinePanel: some View {
        VStack(spacing: Space.xs) {
            HStack(spacing: Space.s) {
                Button { vm.addZoomAtPlayhead() } label: {
                    Label("Zoom", systemImage: "plus.magnifyingglass")
                        .font(.studioMeta.weight(.medium))
                }
                .buttonStyle(.glassCapsule(size: .small))
                .help("Add Zoom (Z)")

                Button { vm.addSpeedAtPlayhead(rate: 2.0) } label: {
                    Label("Speed", systemImage: "gauge.with.dots.needle.67percent")
                        .font(.studioMeta.weight(.medium))
                }
                .buttonStyle(.glassCapsule(size: .small))
                .help("Add 2× Speed (S)")

                Button("Set In") { vm.setTrimInAtPlayhead() }
                    .buttonStyle(.glassCapsule(size: .small))
                    .help("Set Trim In (I)")

                Button("Set Out") { vm.setTrimOutAtPlayhead() }
                    .buttonStyle(.glassCapsule(size: .small))
                    .help("Set Trim Out (O)")

                if vm.isTrimmed {
                    Button("Reset Trim") { vm.resetTrim() }
                        .buttonStyle(.glassCapsule(size: .small))
                }

                if vm.hasClicks {
                    Button("Auto-Zoom") { vm.suggestAutoZooms() }
                        .buttonStyle(.glassCapsule(size: .small))
                }

                Spacer()

                Text("Trim \(formatTime(vm.project.effectiveTrimStart)) – \(formatTime(vm.project.effectiveTrimEnd))")
                    .font(.studioMeta.monospacedDigit())
                    .foregroundStyle(GlassInk.secondary)
            }
            .padding(.horizontal, Space.m)
            .padding(.top, Space.s)

            if let id = vm.selectedZoomID,
               let idx = vm.project.zoomSegments.firstIndex(where: { $0.id == id }) {
                HStack(spacing: Space.s) {
                    Text("Zoom")
                        .font(.studioMeta.weight(.semibold))
                    GlassSlider(
                        value: $vm.project.zoomSegments[idx].scale,
                        range: 1.2...3.0,
                        label: "Zoom scale",
                        knobSize: 14,
                        trackHeight: 4
                    )
                    .frame(width: 148)
                    Text(String(format: "%.2f×", vm.project.zoomSegments[idx].scale))
                        .font(.studioMeta.monospacedDigit())
                        .foregroundStyle(GlassInk.secondary)
                        .frame(width: 44, alignment: .trailing)
                    Spacer()
                    GlassCircleButton(symbol: "trash", diameter: Hit.compact, iconSize: 13, foreground: .red) {
                        vm.removeZoom(id)
                    }
                    .help("Delete Zoom (⌫)")
                    GlassCircleButton(symbol: "xmark", diameter: Hit.compact, iconSize: 12) {
                        vm.selectedZoomID = nil
                    }
                    .help("Done (Esc)")
                }
                .padding(.horizontal, Space.m)
                .frame(height: Hit.compact)
            } else if let id = vm.selectedSpeedID,
                      let idx = vm.project.speedSegments.firstIndex(where: { $0.id == id }) {
                HStack(spacing: Space.s) {
                    Text("Speed")
                        .font(.studioMeta.weight(.semibold))
                    GlassSegmented(
                        selection: $vm.project.speedSegments[idx].rate,
                        options: Self.speedRates.map { rate in
                            (rate, rate == rate.rounded() ? "\(Int(rate))×" : String(format: "%.1f×", rate))
                        },
                        size: .small,
                        fill: true
                    )
                    .frame(width: 244)
                    Spacer()
                    GlassCircleButton(symbol: "trash", diameter: Hit.compact, iconSize: 13, foreground: .red) {
                        vm.removeSpeed(id)
                    }
                    .help("Delete Speed (⌫)")
                    GlassCircleButton(symbol: "xmark", diameter: Hit.compact, iconSize: 12) {
                        vm.selectedSpeedID = nil
                    }
                    .help("Done (Esc)")
                }
                .padding(.horizontal, Space.m)
                .frame(height: Hit.compact)
            }

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let dur = max(0.1, vm.project.duration)
                let xOf: (Double) -> CGFloat = { t in CGFloat(min(max(t / dur, 0), 1)) * w }

                ZStack(alignment: .leading) {
                    // Background track grid
                    VStack(spacing: 6) {
                        // Video trim lane
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: Corner.inner, style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                            let trimX = xOf(vm.project.effectiveTrimStart)
                            let trimW = max(12, xOf(vm.project.effectiveTrimEnd) - trimX)
                            RoundedRectangle(cornerRadius: Corner.inner, style: .continuous)
                                .fill(isDark ? BrandSolid.darkSelected : BrandSolid.lightSelected)
                                .overlay(RoundedRectangle(cornerRadius: Corner.inner, style: .continuous).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.25))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color.accentColor.opacity(0.85))
                                        .frame(width: 3, height: 14)
                                        .padding(.leading, 4)
                                }
                                .overlay(alignment: .trailing) {
                                    Capsule().fill(Color.accentColor.opacity(0.85))
                                        .frame(width: 3, height: 14)
                                        .padding(.trailing, 4)
                                }
                                .frame(width: trimW)
                                .offset(x: trimX)
                        }
                        .frame(height: 28)

                        // Zoom segments lane
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                            ForEach(vm.project.zoomSegments) { seg in
                                let sx = xOf(seg.start)
                                let sw = max(18, xOf(seg.end) - sx)
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(vm.selectedZoomID == seg.id ? BrandSolid.accent(isDark: isDark).opacity(0.55) : Color.accentColor.opacity(0.28))
                                    .overlay(
                                        Text(String(format: "%.1f×", seg.scale))
                                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(isDark ? BrandSolid.darkInk : BrandSolid.lightInk)
                                    )
                                    .frame(width: sw, height: 22)
                                    .offset(x: sx)
                                    .onTapGesture {
                                        vm.selectedZoomID = seg.id
                                        vm.selectedSpeedID = nil
                                        vm.inspectorTab = .cursor
                                        vm.playhead = seg.start + 0.35
                                        vm.refreshPreview(isDark: isDark)
                                    }
                            }
                        }
                        .frame(height: 22)

                        // Speed segments lane
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                            ForEach(vm.project.speedSegments) { seg in
                                let sx = xOf(seg.start)
                                let sw = max(18, xOf(seg.end) - sx)
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(vm.selectedSpeedID == seg.id ? Color.orange.opacity(0.55) : Color.orange.opacity(0.32))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(vm.selectedSpeedID == seg.id ? Color.orange : .clear, lineWidth: 1.2)
                                    )
                                    .overlay(
                                        Text(String(format: "%.1f×", seg.rate))
                                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                    )
                                    .frame(width: sw, height: 20)
                                    .offset(x: sx)
                                    .onTapGesture {
                                        vm.selectedSpeedID = seg.id
                                        vm.selectedZoomID = nil
                                        vm.playhead = seg.start + 0.25
                                        vm.refreshPreview(isDark: isDark)
                                    }
                                    .help("Select Speed Segment")
                            }
                        }
                        .frame(height: 20)
                    }

                    // Playhead line
                    Rectangle()
                        .fill(BrandSolid.accent(isDark: isDark))
                        .frame(width: 2, height: 84)
                        .offset(x: xOf(vm.playhead) - 1)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            vm.pause()
                            let t = min(max(Double(g.location.x / w) * dur, 0), dur)
                            vm.playhead = t
                            vm.refreshPreview(isDark: isDark)
                        }
                )
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.s)
        }
        .environment(\.insideGlassPanel, true)
        .glassPanel(cornerRadius: Corner.panel, elevation: .medium)
    }

    private var exportSheet: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Export").font(.studioTitle)
            GroupedSection(title: "Output") {
                GroupedRow(label: "Format") {
                    SettingsSegment(options: RecordingExportFormat.allCases, selection: $vm.exportFormat, title: \.title)
                }
                GroupedRow(label: "Resolution") {
                    PillMenuButton(
                        options: RecordingResolutionPreset.allCases,
                        selection: $vm.exportResolution,
                        label: \.title
                    )
                }
                GroupedRow(label: "Frame rate") {
                    if vm.exportFormat == .gif {
                        SettingsSegment(options: [10, 15, 24], selection: $vm.exportFPS, title: { "\($0) fps" })
                    } else {
                        SettingsSegment(options: [30, 60], selection: $vm.exportFPS, title: { "\($0) fps" })
                    }
                }
            }

            if vm.exporting {
                ProgressView(value: vm.exportProgress)
            }
            if let err = vm.exportError {
                Text(err).font(.studioDetail).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(vm.exporting ? "Cancel" : "Close") {
                    if vm.exporting { vm.cancelExport() } else { vm.showExportSheet = false }
                }
                .buttonStyle(.glassCapsule(size: .regular))
                Button("Export") {
                    vm.startExport(isDark: isDark)
                }
                .buttonStyle(.glassCapsule(.prominent, size: .regular))
                .disabled(vm.exporting)
            }
        }
        .padding(Space.xl)
        .frame(width: 440)
        .background(StudioWindowBackdrop().ignoresSafeArea())
        .environment(\.insideGlassPanel, true)
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
