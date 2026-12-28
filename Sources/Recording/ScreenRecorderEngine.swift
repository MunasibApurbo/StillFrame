import AppKit
import AVFoundation
import CoreMedia
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// Native ScreenCaptureKit + AVAssetWriter + AVCaptureSession recorder producing
/// non-destructive `.sfrec` bundles with cursor telemetry, click events, live zoom marks,
/// optional system audio, microphone narration, and webcam overlay.
@MainActor final class ScreenRecorderEngine: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var statusText: String?
    @Published private(set) var hasActiveMic = false
    @Published private(set) var micMuted = false

    var onFinished: ((RecordingProject, URL) -> Void)?
    var onError: ((String) -> Void)?
    var onNotice: ((String) -> Void)?
    var onCancelled: (() -> Void)?

    private var capacityTask: Task<Void, Never>?
    private var starting = false
    private var ending = false
    private var stream: SCStream?
    private let writerBridge = StreamWriterBridge()
    private var pauseOffset: Double = 0
    private var pauseStart: Date?
    private var recordingStartDate: Date?
    private var captureRectPoints: CGRect = .zero
    private var bundleURL: URL?
    private var captureWidth: Int = 0
    private var captureHeight: Int = 0
    private var captureFPS: Int = 60
    private var includesCursor = false
    private var hasWebcam = false
    private var hasMic = false

    private var webcamSession: AVCaptureSession?
    private var webcamOutput: AVCaptureMovieFileOutput?
    private var webcamFinishContinuation: CheckedContinuation<Void, Never>?
    private var micSession: AVCaptureSession?
    private var micOutput: AVCaptureMovieFileOutput?
    private var micFinishContinuation: CheckedContinuation<Void, Never>?

    private var cursorSamples: [CursorSample] = []
    private var clickMonitor: Any?
    private var pollTimer: Timer?
    private var hudWindow: NSWindow?
    private(set) var borderWindows: [NSWindow] = []
    private var borderViews: [RecordingBorderView] = []
    private var trackedWindowID: CGWindowID?
    private var trackedBorderRect: CGRect = .zero
    private var windowTrackTimer: Timer?
    private var globalZoomKeyMonitor: Any?
    private var localZoomKeyMonitor: Any?

    var borderWindow: NSWindow? { borderWindows.first }

    static func mainScreenMaxY(from screens: [CGRect] = NSScreen.screens.map(\.frame)) -> CGFloat {
        screens.first { $0.origin == .zero }?.maxY ?? screens.first?.maxY ?? 1080
    }

    /// Converts a Quartz/ScreenCaptureKit global top-left rect into AppKit global bottom-left coordinates.
    static func appKitRect(fromQuartzRect rect: CGRect, mainScreenMaxY: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainScreenMaxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Computes full-display overlay specs with an optional local cutout strictly outside `targetRect`.
    static func borderOverlaySpecs(
        forQuartzRect rect: CGRect,
        screens: [CGRect],
        mainScreenMaxY: CGFloat
    ) -> [(windowFrame: CGRect, localCutoutRect: CGRect?)] {
        let appKitTarget = appKitRect(fromQuartzRect: rect, mainScreenMaxY: mainScreenMaxY)
        return screens.map { screen in
            let intersection = appKitTarget.intersection(screen)
            if intersection.isNull || intersection.width < 1 || intersection.height < 1 {
                return (screen, nil)
            }
            let local = CGRect(
                x: appKitTarget.minX - screen.minX,
                y: appKitTarget.minY - screen.minY,
                width: appKitTarget.width,
                height: appKitTarget.height
            )
            return (screen, local)
        }
    }

    static func shouldShowRecordingBorder(for sourceKind: RecordingSourceKind) -> Bool {
        sourceKind == .area || sourceKind == .window
    }

    /// Parses the Quartz bounds rect for `targetID` from a `CGWindowListCopyWindowInfo` snapshot.
    static func windowBounds(for targetID: CGWindowID, in info: [[String: Any]]) -> CGRect? {
        for row in info {
            guard let num = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  num == targetID,
                  let dict = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  rect.width >= 2, rect.height >= 2 else { continue }
            return rect
        }
        return nil
    }

    /// Updates active border cutouts in place when a tracked window moves or resizes,
    /// skipping redundant redraws when the rect has not changed.
    @discardableResult
    func updateBorderRectIfChanged(
        _ nextQuartzRect: CGRect,
        screens: [CGRect] = NSScreen.screens.map(\.frame),
        mainScreenMaxY: CGFloat? = nil
    ) -> Bool {
        guard nextQuartzRect != trackedBorderRect,
              nextQuartzRect.width >= 2, nextQuartzRect.height >= 2 else {
            return false
        }
        trackedBorderRect = nextQuartzRect
        captureRectPoints = nextQuartzRect
        let resolvedMaxY = mainScreenMaxY ?? Self.mainScreenMaxY(from: screens)
        let specs = Self.borderOverlaySpecs(forQuartzRect: nextQuartzRect, screens: screens, mainScreenMaxY: resolvedMaxY)
        if specs.count == borderWindows.count && zip(specs, borderWindows).allSatisfy({ $0.windowFrame == $1.frame }) {
            for (view, spec) in zip(borderViews, specs) {
                view.updateCutoutRect(spec.localCutoutRect)
            }
        } else {
            showBorder(forQuartzRect: nextQuartzRect, screens: screens, mainScreenMaxY: resolvedMaxY)
        }
        return true
    }

    isolated deinit {
        capacityTask?.cancel()
        stopWindowTracking()
        hideBorder()
        hideHUD()
    }

    func start(
        config: RecordingConfig,
        display: SCDisplay? = nil,
        window: SCWindow? = nil,
        areaRect: CGRect? = nil,
        folder: URL,
        excludedWindowIDs: Set<CGWindowID> = []
    ) async {
        guard !starting, !isRecording, !ending else { return }
        starting = true
        defer { starting = false }

        if config.countdownSeconds > 0 {
            let panel = CountdownOverlay()
            let proceeded = await panel.run(seconds: config.countdownSeconds, labelPrefix: "Recording")
            guard proceeded else {
                onCancelled?()
                return
            }
        }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let targetRect: CGRect
            let scale: CGFloat
            let selectedWindow: SCWindow?
            let selectedDisplay: SCDisplay?

            switch config.sourceKind {
            case .window:
                guard let win = window ?? content.windows.first(where: { $0.isOnScreen && $0.frame.width > 200 }) else {
                    throw NSError(domain: "Stillframe", code: 10, userInfo: [NSLocalizedDescriptionKey: "No window selected."])
                }
                selectedWindow = win
                selectedDisplay = nil
                targetRect = win.frame
                scale = CGFloat(SCContentFilter(desktopIndependentWindow: win).pointPixelScale)
            case .area:
                guard let scr = display ?? content.displays.first else {
                    throw CaptureFailure.noDisplay
                }
                selectedWindow = nil
                selectedDisplay = scr
                targetRect = areaRect ?? scr.frame
                scale = CGFloat(NSScreen.screens.first { $0.displayID == scr.displayID }?.backingScaleFactor ?? 2)
            case .display:
                guard let scr = display ?? content.displays.first else {
                    throw CaptureFailure.noDisplay
                }
                selectedWindow = nil
                selectedDisplay = scr
                targetRect = scr.frame
                scale = CGFloat(NSScreen.screens.first { $0.displayID == scr.displayID }?.backingScaleFactor ?? 2)
            }

            // Build border + HUD before SCContentFilter so both are explicitly excluded
            // in addition to sharingType = .none (belt and suspenders).
            if Self.shouldShowRecordingBorder(for: config.sourceKind) {
                showBorder(forQuartzRect: targetRect)
            }
            var allExcluded = excludedWindowIDs
            allExcluded.formUnion(activeBorderWindowIDs)
            if let hid = activeHUDWindowID { allExcluded.insert(hid) }

            let filter: SCContentFilter
            if let selectedWindow {
                filter = SCContentFilter(desktopIndependentWindow: selectedWindow)
            } else if let selectedDisplay {
                let excluded = content.windows.filter { allExcluded.contains($0.windowID) }
                filter = SCContentFilter(display: selectedDisplay, excludingWindows: excluded)
            } else {
                throw CaptureFailure.noDisplay
            }

            let pixelW = max(2, Int((targetRect.width * scale / 2).rounded()) * 2)
            let pixelH = max(2, Int((targetRect.height * scale / 2).rounded()) * 2)

            let bundle = RecordingProject.createSuggestedBundleURL(in: folder)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            self.bundleURL = bundle
            try Self.checkFreeSpace(at: bundle)
            let screenURL = bundle.appendingPathComponent("screen.mov")

            let writer = try AVAssetWriter(outputURL: screenURL, fileType: .mov)
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: pixelW,
                AVVideoHeightKey: pixelH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: pixelW * pixelH * config.fps / 7,
                    AVVideoExpectedSourceFrameRateKey: config.fps
                ]
            ]
            let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            vInput.expectsMediaDataInRealTime = true
            guard writer.canAdd(vInput) else {
                throw NSError(domain: "Stillframe", code: 11, userInfo: [NSLocalizedDescriptionKey: "Video encoder unavailable."])
            }
            writer.add(vInput)

            var aInput: AVAssetWriterInput?
            if config.capturesSystemAudio {
                let audioSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 128_000
                ]
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
                ai.expectsMediaDataInRealTime = true
                if writer.canAdd(ai) {
                    writer.add(ai)
                    aInput = ai
                }
            }

            guard writer.startWriting() else {
                throw writer.error ?? NSError(domain: "Stillframe", code: 12, userInfo: [NSLocalizedDescriptionKey: "Recorder failed to start."])
            }

            let scConfig = SCStreamConfiguration()
            scConfig.width = pixelW
            scConfig.height = pixelH
            scConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.fps))
            scConfig.pixelFormat = kCVPixelFormatType_32BGRA
            scConfig.showsCursor = config.includesSystemCursor
            scConfig.capturesAudio = config.capturesSystemAudio
            scConfig.queueDepth = 5
            if config.sourceKind == .area, let scr = display ?? content.displays.first {
                scConfig.sourceRect = CGRect(
                    x: targetRect.minX - scr.frame.minX,
                    y: targetRect.minY - scr.frame.minY,
                    width: targetRect.width,
                    height: targetRect.height
                )
            }

            self.writerBridge.configure(writer: writer, videoInput: vInput, audioInput: aInput)
            self.captureRectPoints = targetRect
            self.captureWidth = pixelW
            self.captureHeight = pixelH
            self.captureFPS = config.fps
            self.includesCursor = config.includesSystemCursor
            self.cursorSamples = []
            self.pauseOffset = 0
            self.pauseStart = nil
            self.recordingStartDate = Date()
            self.hasWebcam = false
            self.hasMic = false

            if config.capturesWebcam {
                let granted = await ensureCaptureAuthorization(for: .video)
                if granted {
                    self.hasWebcam = startWebcamCapture(to: bundle.appendingPathComponent("webcam.mov"))
                } else {
                    onNotice?("Camera permission required")
                }
            }
            if config.capturesMic {
                let granted = await ensureCaptureAuthorization(for: .audio)
                if granted {
                    self.hasMic = startMicCapture(to: bundle.appendingPathComponent("mic.m4a"))
                    self.hasActiveMic = self.hasMic
                    self.micMuted = false
                } else {
                    onNotice?("Microphone permission required")
                }
            } else {
                self.hasActiveMic = false
                self.micMuted = false
            }

            let scStream = SCStream(filter: filter, configuration: scConfig, delegate: self)
            let queue = DispatchQueue(label: "com.stillframe.recorder.stream", qos: .userInteractive)
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if aInput != nil {
                try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            }
            showHUD()
            try await scStream.startCapture()

            self.stream = scStream
            self.isRecording = true
            self.isPaused = false
            self.elapsed = 0
            startTelemetry()
            if let winID = selectedWindow?.windowID {
                startWindowTracking(windowID: winID, initialRect: targetRect)
            }
        } catch {
            cleanupFailed()
            onError?(error.localizedDescription)
        }
    }

    func togglePause() {
        guard isRecording else { return }
        if isPaused {
            if let pauseStart {
                pauseOffset += Date().timeIntervalSince(pauseStart)
            }
            pauseStart = nil
            isPaused = false
            for view in borderViews { view.setPaused(false) }
            writerBridge.setPaused(false)
        } else {
            pauseStart = Date()
            isPaused = true
            for view in borderViews { view.setPaused(true) }
            writerBridge.setPaused(true)
        }
    }

    func toggleMicMute() {
        guard isRecording, hasActiveMic else { return }
        micMuted.toggle()
        micOutput?.connection(with: .audio)?.isEnabled = !micMuted
    }

    func dropZoomMarker() {
        guard isRecording, !isPaused else { return }
        let pt = normalizedMousePoint()
        cursorSamples.append(CursorSample(t: elapsed, x: pt.x, y: pt.y, clicked: false, isMarker: true))
    }

    func cancel() async {
        guard isRecording, !ending else { return }
        ending = true
        defer { ending = false }
        stopWindowTracking()
        stopTelemetry()
        hideBorder()
        hideHUD()
        try? await stream?.stopCapture()
        stream = nil
        await stopAuxiliaryCaptures()
        writerBridge.cancel()
        if let bundleURL { try? FileManager.default.removeItem(at: bundleURL) }
        self.bundleURL = nil
        isRecording = false; isPaused = false; elapsed = 0
        hasActiveMic = false; micMuted = false
        pauseStart = nil; pauseOffset = 0
        onCancelled?()
    }

    func stop() async {
        guard isRecording, !ending else { return }
        ending = true
        defer { ending = false }
        if isPaused, let pauseStart {
            pauseOffset += Date().timeIntervalSince(pauseStart)
            self.pauseStart = nil
            if let start = recordingStartDate {
                elapsed = max(0, Date().timeIntervalSince(start) - pauseOffset)
            }
        }
        stopWindowTracking()
        stopTelemetry()
        hideBorder()
        hideHUD()
        let finalDuration = max(0.2, elapsed)
        let savedBundle = bundleURL
        let savedSamples = cursorSamples
        let savedW = captureWidth
        let savedH = captureHeight
        let savedFPS = Double(captureFPS)
        let savedWebcam = hasWebcam
        let savedMic = hasMic
        let hideCursorOverlay = includesCursor

        try? await stream?.stopCapture()
        stream = nil

        await stopAuxiliaryCaptures()
        let failure = await writerBridge.finish()
        isRecording = false; isPaused = false; elapsed = 0
        hasActiveMic = false; micMuted = false
        pauseStart = nil; pauseOffset = 0
        bundleURL = nil

        if let failure {
            onError?(failure)
            return
        }
        guard let savedBundle else { return }
        let autoZooms = RecordingProject.suggestAutoZooms(from: savedSamples, duration: finalDuration)
        var project = RecordingProject(
            title: savedBundle.deletingPathExtension().lastPathComponent,
            duration: finalDuration,
            width: savedW,
            height: savedH,
            fps: savedFPS,
            screenFilename: "screen.mov",
            webcamFilename: savedWebcam ? "webcam.mov" : nil,
            micFilename: savedMic ? "mic.m4a" : nil,
            cursorSamples: savedSamples,
            trimStart: 0,
            trimEnd: finalDuration,
            zoomSegments: autoZooms,
            cursor: CursorEffectConfig(enabled: !hideCursorOverlay),
            webcam: WebcamOverlayConfig(enabled: savedWebcam)
        )
        project.bundleURL = savedBundle
        do {
            try RecordingProject.save(project, to: savedBundle)
        } catch {
            onError?("Could not save the project. The video is in \(savedBundle.path). \(error.localizedDescription)")
            return
        }
        onFinished?(project, savedBundle)
    }

    // MARK: - Cursor Telemetry & Live Hotkey (⌘⌥Z)

    private func normalizedMousePoint() -> CGPoint {
        let loc = NSEvent.mouseLocation
        let screenH = NSScreen.screens.first { $0.frame.origin == .zero }?.frame.maxY
            ?? NSScreen.main?.frame.maxY
            ?? 1080
        // Convert AppKit bottom-left to CG top-left matching SCDisplay/SCWindow frames.
        let topLeft = CGPoint(x: loc.x, y: screenH - loc.y)
        let nx = (topLeft.x - captureRectPoints.minX) / max(1, captureRectPoints.width)
        let ny = (topLeft.y - captureRectPoints.minY) / max(1, captureRectPoints.height)
        return CGPoint(x: min(max(nx, 0), 1), y: min(max(ny, 0), 1))
    }

    // Leave room for the final movie index, audio and project metadata.
    static func checkFreeSpace(at url: URL) throws {
        var fresh = url
        fresh.removeCachedResourceValue(forKey: .volumeAvailableCapacityKey)
        guard let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey]) else { return }
        try requireRecordingCapacity(values.volumeAvailableCapacity)
    }

    static func requireRecordingCapacity(_ bytes: Int?) throws {
        if let bytes, bytes < 256 * 1024 * 1024 { throw CocoaError(.fileWriteOutOfSpace) }
    }

    private func startTelemetry() {
        if let url = bundleURL {
            capacityTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    do { try Self.checkFreeSpace(at: url) }
                    catch CocoaError.fileWriteOutOfSpace {
                        guard let self, self.bundleURL == url, !self.ending else { return }
                        self.capacityTask = nil
                        await self.stop()
                        self.onNotice?("Recording stopped because disk space is low.")
                        return
                    } catch { continue }
                }
            }
        }
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, !self.isPaused, let start = self.recordingStartDate else { return }
                self.elapsed = max(self.elapsed, Date().timeIntervalSince(start) - self.pauseOffset)
                let pt = self.normalizedMousePoint()
                self.cursorSamples.append(CursorSample(t: self.elapsed, x: pt.x, y: pt.y, clicked: false))
            }
        }
        t.tolerance = 0.005
        pollTimer = t

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, !self.isPaused else { return }
                let pt = self.normalizedMousePoint()
                self.cursorSamples.append(CursorSample(t: self.elapsed, x: pt.x, y: pt.y, clicked: true))
            }
        }

        globalZoomKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "z" {
                Task { @MainActor [weak self] in self?.dropZoomMarker() }
            }
        }
        localZoomKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "z" {
                self?.dropZoomMarker()
                return nil
            }
            return event
        }
    }

    private func stopTelemetry() {
        capacityTask?.cancel()
        capacityTask = nil
        pollTimer?.invalidate(); pollTimer = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        if let globalZoomKeyMonitor { NSEvent.removeMonitor(globalZoomKeyMonitor); self.globalZoomKeyMonitor = nil }
        if let localZoomKeyMonitor { NSEvent.removeMonitor(localZoomKeyMonitor); self.localZoomKeyMonitor = nil }
    }

    // MARK: - Optional Webcam & Mic

    private func ensureCaptureAuthorization(for mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: mediaType)
        default: return false
        }
    }

    private func stopAuxiliaryCaptures() async {
        if let out = webcamOutput, out.isRecording {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                webcamFinishContinuation = cont
                out.stopRecording()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    self?.resumeWebcamContinuation()
                }
            }
        }
        webcamSession?.stopRunning()
        webcamSession = nil; webcamOutput = nil

        if let out = micOutput, out.isRecording {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                micFinishContinuation = cont
                out.stopRecording()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    self?.resumeMicContinuation()
                }
            }
        }
        micSession?.stopRunning()
        micSession = nil; micOutput = nil
    }

    private func resumeWebcamContinuation() {
        let cont = webcamFinishContinuation
        webcamFinishContinuation = nil
        cont?.resume()
    }

    private func resumeMicContinuation() {
        let cont = micFinishContinuation
        micFinishContinuation = nil
        cont?.resume()
    }

    private func startWebcamCapture(to url: URL) -> Bool {
        guard AVCaptureDevice.authorizationStatus(for: .video) != .denied,
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let session = AVCaptureSession()
        session.sessionPreset = .hd1280x720
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        let output = AVCaptureMovieFileOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        session.startRunning()
        output.startRecording(to: url, recordingDelegate: self)
        webcamSession = session
        webcamOutput = output
        return true
    }

    private func startMicCapture(to url: URL) -> Bool {
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .denied,
              let device = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        let session = AVCaptureSession()
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        let output = AVCaptureMovieFileOutput()
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        session.startRunning()
        output.startRecording(to: url, recordingDelegate: self)
        micSession = session
        micOutput = output
        return true
    }

    private func cleanupFailed() {
        stopWindowTracking()
        stopTelemetry()
        hideBorder()
        hideHUD()
        webcamOutput?.stopRecording(); webcamSession?.stopRunning()
        webcamSession = nil; webcamOutput = nil
        micOutput?.stopRecording(); micSession?.stopRunning()
        micSession = nil; micOutput = nil
        resumeWebcamContinuation()
        resumeMicContinuation()
        writerBridge.cancel()
        stream = nil
        isRecording = false; isPaused = false; elapsed = 0
        hasActiveMic = false; micMuted = false
        pauseStart = nil; pauseOffset = 0
        if let bundleURL { try? FileManager.default.removeItem(at: bundleURL) }
        bundleURL = nil
    }

    // MARK: - Click-Through Full-Display Dimming Scrim + Region Border (never captured via sharingType = .none)

    func showBorder(
        forQuartzRect rect: CGRect,
        screens: [CGRect] = NSScreen.screens.map(\.frame),
        mainScreenMaxY: CGFloat? = nil
    ) {
        hideBorder()
        guard rect.width >= 2, rect.height >= 2 else { return }
        trackedBorderRect = rect
        let resolvedMaxY = mainScreenMaxY ?? Self.mainScreenMaxY(from: screens)
        let specs = Self.borderOverlaySpecs(forQuartzRect: rect, screens: screens, mainScreenMaxY: resolvedMaxY)
        for spec in specs {
            let panel = NSPanel(
                contentRect: spec.windowFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.title = "StillframeRecordingBorder"
            panel.level = .statusBar
            panel.sharingType = .none
            panel.ignoresMouseEvents = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let view = RecordingBorderView(
                frame: CGRect(origin: .zero, size: spec.windowFrame.size),
                cutoutRect: spec.localCutoutRect
            )
            panel.contentView = view
            panel.orderFrontRegardless()
            borderViews.append(view)
            borderWindows.append(panel)
        }
    }

    func hideBorder() {
        for win in borderWindows {
            win.orderOut(nil)
            win.contentView = nil
        }
        borderWindows.removeAll()
        borderViews.removeAll()
        trackedBorderRect = .zero
    }

    private func startWindowTracking(windowID: CGWindowID, initialRect: CGRect) {
        stopWindowTracking()
        trackedWindowID = windowID
        trackedBorderRect = initialRect
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording, let targetID = self.trackedWindowID else { return }
                guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], targetID) as? [[String: Any]],
                      let rect = Self.windowBounds(for: targetID, in: list) else { return }
                self.updateBorderRectIfChanged(rect)
            }
        }
        t.tolerance = 0.01
        windowTrackTimer = t
    }

    private func stopWindowTracking() {
        windowTrackTimer?.invalidate()
        windowTrackTimer = nil
        trackedWindowID = nil
    }

    var activeBorderWindowIDs: Set<CGWindowID> {
        Set(borderWindows.compactMap { $0.windowNumber > 0 ? CGWindowID($0.windowNumber) : nil })
    }

    var activeBorderWindowID: CGWindowID? {
        guard let num = borderWindow?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }

    // MARK: - Minimal Floating Recording Pill (excluded from stream via sharingType = .none)

    private func showHUD() {
        let content = RecordingHUDView(recorder: self)
        let host = NSHostingController(rootView: content)
        let hudSize = NSSize(width: 344, height: 48)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: hudSize),
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "StillframeRecordingHUD"
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.sharingType = .none
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentViewController = host
        applyConfiguredAppearance(to: panel)
        if let scr = NSScreen.underPointer?.visibleFrame ?? NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: scr.midX - hudSize.width / 2, y: scr.minY + 34))
        }
        panel.orderFrontRegardless()
        hudWindow = panel
    }

    private func hideHUD() {
        hudWindow?.orderOut(nil)
        hudWindow = nil
    }

    var activeHUDWindowID: CGWindowID? {
        guard let num = hudWindow?.windowNumber, num > 0 else { return nil }
        return CGWindowID(num)
    }
}

/// Queue-isolated AVAssetWriter bridge that appends video/audio off the main actor
/// and rebases sample timestamps cleanly across pauses so cursor telemetry stays in sync.
final class StreamWriterBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var firstSampleTime: CMTime?
    private var paused = false
    private var pauseStartPTS: CMTime?
    private var pausedOffset: CMTime = .zero

    func configure(writer: AVAssetWriter, videoInput: AVAssetWriterInput, audioInput: AVAssetWriterInput?) {
        lock.withLock {
            self.writer = writer
            self.videoInput = videoInput
            self.audioInput = audioInput
            self.firstSampleTime = nil
            self.paused = false
            self.pauseStartPTS = nil
            self.pausedOffset = .zero
        }
    }

    func setPaused(_ isPaused: Bool) {
        lock.withLock {
            if isPaused && !paused {
                paused = true
                pauseStartPTS = nil
            } else if !isPaused && paused {
                paused = false
                // pauseStartPTS is applied on the next incoming frame PTS.
            }
        }
    }

    func append(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
        // ScreenCaptureKit can send status-only samples without a video frame.
        guard type != .screen || CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isNumeric else { return }
        lock.withLock {
            guard let writer, writer.status == .writing else { return }
            if paused {
                if pauseStartPTS == nil { pauseStartPTS = rawPTS }
                return
            }
            if let pauseStart = pauseStartPTS {
                let delta = CMTimeSubtract(rawPTS, pauseStart)
                if CMTimeCompare(delta, .zero) > 0 {
                    pausedOffset = CMTimeAdd(pausedOffset, delta)
                }
                pauseStartPTS = nil
            }
            // Avoid allocating retimed copies when the encoder is backlogged.
            let input: AVAssetWriterInput?
            switch type {
            case .screen: input = videoInput
            case .audio: input = audioInput
            default: return
            }
            guard let input, input.isReadyForMoreMediaData else { return }
            guard firstSampleTime != nil || type == .screen else { return }
            let buffer: CMSampleBuffer
            if CMTimeCompare(pausedOffset, .zero) > 0 {
                guard let adjusted = Self.retime(sampleBuffer, offset: pausedOffset) else { return }
                buffer = adjusted
            } else {
                buffer = sampleBuffer
            }
            if firstSampleTime == nil {
                let start = CMSampleBufferGetPresentationTimeStamp(buffer)
                writer.startSession(atSourceTime: start)
                firstSampleTime = start
            }
            input.append(buffer)
        }
    }

    func cancel() {
        let w: AVAssetWriter? = lock.withLock {
            let old = writer
            writer = nil; videoInput = nil; audioInput = nil
            firstSampleTime = nil; paused = false; pauseStartPTS = nil; pausedOffset = .zero
            return old
        }
        w?.cancelWriting()
    }

    func finish() async -> String? {
        let state: (AVAssetWriter?, AVAssetWriterInput?, AVAssetWriterInput?, Bool) = lock.withLock {
            let s = (writer, videoInput, audioInput, firstSampleTime != nil)
            writer = nil; videoInput = nil; audioInput = nil
            firstSampleTime = nil; paused = false; pauseStartPTS = nil; pausedOffset = .zero
            return s
        }
        guard let writer = state.0 else { return "Recording was interrupted." }
        if writer.status == .writing {
            guard state.3 else {
                writer.cancelWriting()
                return "No video frames were captured."
            }
            state.1?.markAsFinished()
            state.2?.markAsFinished()
            await writer.finishWriting()
        }
        guard writer.status == .completed else {
            return writer.error?.localizedDescription ?? "The video could not be finalized."
        }
        return nil
    }

    private static func retime(_ sample: CMSampleBuffer, offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr,
              count > 0 else { return nil }
        var timing = Array(repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else { return nil }
        for i in 0..<timing.count {
            if timing[i].presentationTimeStamp.isNumeric {
                timing[i].presentationTimeStamp = CMTimeSubtract(timing[i].presentationTimeStamp, offset)
            }
            if timing[i].decodeTimeStamp.isNumeric {
                timing[i].decodeTimeStamp = CMTimeSubtract(timing[i].decodeTimeStamp, offset)
            }
        }
        var out: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sample, sampleTimingEntryCount: count, sampleTimingArray: &timing, sampleBufferOut: &out) == noErr else {
            return nil
        }
        return out
    }
}

extension ScreenRecorderEngine: SCStreamOutput, SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
        writerBridge.append(sampleBuffer, type: type)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.stream === stream, !self.ending else { return }
            // The capture stream has already stopped. Finalize any frames
            // that reached the writer rather than deleting an active project.
            self.stream = nil
            await self.stop()
            self.onNotice?("Capture interrupted. " + error.localizedDescription)
        }
    }
}

extension ScreenRecorderEngine: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let isWebcam = outputFileURL.lastPathComponent == "webcam.mov"
        Task { @MainActor [weak self] in
            if isWebcam {
                self?.resumeWebcamContinuation()
            } else {
                self?.resumeMicContinuation()
            }
        }
    }
}

final class RecordingBorderView: NSView {
    private(set) var cutoutRect: CGRect?
    private(set) var isPaused = false

    init(frame: NSRect, cutoutRect: CGRect?) {
        self.cutoutRect = cutoutRect
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        needsDisplay = true
    }

    func updateCutoutRect(_ rect: CGRect?) {
        guard cutoutRect != rect else { return }
        cutoutRect = rect
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        draw(in: ctx, bounds: bounds)
    }

    func draw(in ctx: CGContext, bounds: CGRect) {
        // Match screenshot selection scrim exactly via even-odd cutout strictly outside the recorded region.
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(SelectionFrameStyle.selectedMaskAlpha).cgColor)
        if let cutoutRect {
            let hole = cutoutRect.insetBy(
                dx: -SelectionFrameStyle.recordingHoleOutset,
                dy: -SelectionFrameStyle.recordingHoleOutset
            ).intersection(bounds)
            ctx.beginPath()
            ctx.addRect(bounds)
            if !hole.isNull {
                ctx.addRect(hole)
            }
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()

            let outline = cutoutRect.insetBy(
                dx: -SelectionFrameStyle.recordingOutlineOutset,
                dy: -SelectionFrameStyle.recordingOutlineOutset
            )
            // Exact same dark casing + white border + 4 corner circles as EditorCanvas.drawOverlay.
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(SelectionFrameStyle.outerStrokeAlpha).cgColor)
            ctx.setLineWidth(SelectionFrameStyle.outerStrokeWidth)
            ctx.stroke(outline)

            let innerColor = isPaused
                ? NSColor.systemOrange.withAlphaComponent(SelectionFrameStyle.innerStrokeAlpha).cgColor
                : NSColor.white.withAlphaComponent(SelectionFrameStyle.innerStrokeAlpha).cgColor
            ctx.setStrokeColor(innerColor)
            ctx.setLineWidth(SelectionFrameStyle.innerStrokeWidth)
            ctx.stroke(outline)

            let d = SelectionFrameStyle.cornerHandleDiameter
            let r = d / 2
            let corners = [
                CGPoint(x: outline.minX, y: outline.minY),
                CGPoint(x: outline.maxX, y: outline.minY),
                CGPoint(x: outline.minX, y: outline.maxY),
                CGPoint(x: outline.maxX, y: outline.maxY)
            ]
            for p in corners {
                let handle = CGRect(x: p.x - r, y: p.y - r, width: d, height: d)
                ctx.setFillColor(isPaused ? NSColor.systemOrange.cgColor : NSColor.white.cgColor)
                ctx.fillEllipse(in: handle)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(SelectionFrameStyle.cornerHandleStrokeAlpha).cgColor)
                ctx.setLineWidth(SelectionFrameStyle.cornerHandleStrokeWidth)
                ctx.strokeEllipse(in: handle)
            }
            ctx.restoreGState()
        } else {
            ctx.fill(bounds)
            ctx.restoreGState()
        }
    }
}

private struct RecordingHUDView: View {
    @ObservedObject var recorder: ScreenRecorderEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    @State private var marked = false
    @State private var stopTick = 0

    private var clock: String {
        let total = max(0, Int(recorder.elapsed.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var body: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: 7) {
                Circle()
                    .fill(recorder.isPaused ? Color.orange : Color.red)
                    .frame(width: 8.5, height: 8.5)
                    .opacity(!recorder.isPaused && pulse ? 0.45 : 1.0)
                    .scaleEffect(!recorder.isPaused && pulse ? 0.88 : 1.0)
                    .animation(
                        recorder.isPaused || reduceMotion
                            ? .default
                            : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                        value: pulse
                    )
                Text(clock)
                    .font(.studioDetail.weight(.semibold).monospacedDigit())
                    .frame(width: 44, alignment: .leading)
            }
            Divider().frame(height: 18)
            GlassCircleButton(
                symbol: recorder.isPaused ? "play.fill" : "pause.fill",
                diameter: Hit.compact,
                iconSize: 13
            ) {
                recorder.togglePause()
            }
            .help(recorder.isPaused ? "Resume" : "Pause")
            .accessibilityLabel(recorder.isPaused ? "Resume Recording" : "Pause Recording")

            GlassCircleButton(
                symbol: recorder.micMuted ? "mic.slash" : "mic",
                diameter: Hit.compact,
                iconSize: 14,
                foreground: recorder.micMuted ? .secondary : .primary
            ) {
                recorder.toggleMicMute()
            }
            .disabled(!recorder.hasActiveMic)
            .help(recorder.hasActiveMic ? (recorder.micMuted ? "Unmute Microphone" : "Mute Microphone") : "Microphone Off")
            .accessibilityLabel(recorder.micMuted ? "Unmute Microphone" : "Mute Microphone")

            GlassCircleButton(
                symbol: marked ? "checkmark" : "plus.magnifyingglass",
                diameter: Hit.compact,
                iconSize: 14
            ) {
                recorder.dropZoomMarker()
                marked = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    marked = false
                }
            }
            .help("Add Zoom Marker (⌘⌥Z)")
            .accessibilityLabel("Add Zoom Marker")

            GlassCircleButton(
                symbol: "trash",
                diameter: Hit.compact,
                iconSize: 14,
                foreground: .secondary
            ) {
                Task { await recorder.cancel() }
            }
            .help("Discard Recording")
            .accessibilityLabel("Discard Recording")

            Button {
                if !reduceMotion { stopTick += 1 }
                Task { await recorder.stop() }
            } label: {
                HStack(spacing: 5) {
                    HoverSymbol(
                        systemName: "stop.fill",
                        size: 10,
                        weight: .semibold,
                        active: true,
                        hoverTick: stopTick
                    )
                    .foregroundStyle(.red)
                    Text("Stop")
                        .font(.studioDetail.weight(.semibold))
                }
            }
            .buttonStyle(.glassCapsule(.prominent, size: .small))
            .help("Stop Recording")
            .accessibilityLabel("Stop Recording")
        }
        .padding(.horizontal, 12)
        .frame(width: 344, height: 48)
        .environment(\.insideGlassPanel, true)
        .glassSurface(Capsule(), interactive: true, elevation: .high)
        .studioAppearance()
        .onAppear {
            if !reduceMotion && !recorder.isPaused { pulse = true }
        }
        .onChange(of: recorder.isPaused) { _, paused in
            pulse = !paused && !reduceMotion
        }
    }
}
