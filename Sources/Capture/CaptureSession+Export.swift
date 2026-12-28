import AppKit

extension CaptureSession {
    func stitchMoreImages(base: CGImage, logicalScale: CGFloat) async throws {
        suspend()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Combine"

        let directionControl = NSSegmentedControl(labels: ["Vertical", "Horizontal"], trackingMode: .selectOne, target: nil, action: nil)
        directionControl.selectedSegment = 0
        let accessory = NSView(frame: CGRect(x: 0, y: 0, width: 260, height: 34))
        let label = NSTextField(labelWithString: "Layout:")
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.frame = CGRect(x: 8, y: 8, width: 52, height: 18)
        directionControl.frame = CGRect(x: 64, y: 5, width: 180, height: 24)
        accessory.addSubview(label)
        accessory.addSubview(directionControl)
        panel.accessoryView = accessory

        guard panel.runModal() == .OK, !panel.urls.isEmpty else {
            resume()
            return
        }
        let direction: StitchDirection = directionControl.selectedSegment == 1 ? .horizontal : .vertical
        let urls = panel.urls
        let combined = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            let loaded = urls.compactMap { ImageFile.load($0) }
            guard !loaded.isEmpty else { return nil }
            return ImageStitcher.combine([base] + loaded, direction: direction)
        }.value
        guard let combined else {
            resume()
            throw FileFailure.read
        }
        keepOnly(nil)
        openEditor(combined, title: "Combined", logicalScale: logicalScale)
    }

    func saveAs(_ image: CGImage) async throws {
        suspend()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        let format = owner.state.format
        let quality = owner.state.functions.exportQuality.value
        let alsoCopy = owner.state.functions.copyOnSave
        panel.allowedContentTypes = [format.type]
        panel.canCreateDirectories = true
        panel.directoryURL = owner.state.folder
        panel.nameFieldStringValue = ImageFile.suggestedName(prefix: owner.state.functions.filenamePrefix) + "." + format.ext
        guard panel.runModal() == .OK, let url = panel.url else { resume(); return }
        try await ImageFile.write(image, to: url, format: format, quality: quality)
        owner.state.record(url, image: image)
        if alsoCopy {
            let payload = try await CaptureClipboard.prepare(image)
            try CaptureClipboard.write(payload)
        }
        end()
        owner.notice(alsoCopy ? "Saved & Copied" : "Saved")
    }

    func printImage(_ image: CGImage) {
        let view = NSImageView(frame: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        view.image = NSImage(cgImage: image, size: view.bounds.size)
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        suspend()
        let result = NSPrintOperation(view: view, printInfo: info).run()
        if result { end() } else { resume() }
    }

    func shareLink(_ image: CGImage, search: Bool, canvas: EditorCanvas) {
        let expiration = owner.state.functions.linkExpiration
        let address = owner.state.functions.customUploadURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let customEndpoint = search ? nil : TemporaryLink.validatedCustomEndpoint(address)
        if !search && !address.isEmpty && customEndpoint == nil {
            alertOverEditor("Invalid upload address", detail: "Check the upload address in Settings → Export.")
            return
        }
        suspend()
        let detail: String
        if search {
            detail = "Uploads the image to Litterbox (\(expiration.title.lowercased()) expiry) and shares its link with Google Lens."
        } else if let customEndpoint {
            let scheme = customEndpoint.scheme?.lowercased() ?? ""
            let host = customEndpoint.host ?? "your endpoint"
            detail = scheme == "http"
                ? "Uploads image over unencrypted HTTP to \(host)."
                : "Uploads image to \(host)."
        } else {
            detail = "Uploads image to Litterbox (\(expiration.title.lowercased()) expiry)."
        }
        let yes = owner.confirm(
            search ? "Visual Search?" : "Temp Link?",
            detail: detail,
            button: search ? "Search" : "Upload"
        )
        resume()
        guard yes else { return }
        canvas.busyText = "Uploading · Esc"
        let id = activeID
        upload = Task {
            do {
                let link = try await TemporaryLink.upload(image, expiration: expiration, customEndpoint: customEndpoint)
                guard activeID == id, !Task.isCancelled else { return }
                upload = nil; canvas.busyText = nil
                if search {
                    for window in windows { window.orderOut(nil) }
                    guard NSWorkspace.shared.open(TemporaryLink.searchURL(for: link)) else { resume(); throw CaptureFailure.browser }
                    previousApp = nil; returnToStudio = false
                    end()
                } else {
                    try CaptureClipboard.writeText(link.absoluteString)
                    end(); owner.notice("Link copied")
                }
            } catch {
                guard activeID == id, !Task.isCancelled else { return }
                upload = nil; canvas.busyText = nil
                alertOverEditor("Share failed", detail: error.localizedDescription)
            }
        }
    }

    func playShutterSound() {
        guard owner.state.functions.captureSound,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let sound = Self.shutterSound else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    nonisolated func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        let choseService = service != nil
        let pickerID = ObjectIdentifier(sharingServicePicker)
        DispatchQueue.main.async { [weak self] in
            if choseService {
                self?.end()
            } else if self?.picker.map(ObjectIdentifier.init) == pickerID {
                self?.picker = nil
            }
        }
    }
}
