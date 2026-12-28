import AppKit

@main enum StillframeApp {
    @MainActor static func main() {
        SuitePreferenceImport.migrate(from: "com.stillframe.capture", keys: [
            "captureMode", "format", "recordingFormat", "recordingResolution",
            "folder", "saved", "savedRecordings", "shortcutsConfig"
        ])
        let application = NSApplication.shared
        let controller = AppController()
        application.delegate = controller
        withExtendedLifetime(controller) { application.run() }
    }
}
