import AppIntents
import Foundation

enum IntentCaptureMode: String, AppEnum {
    case area, window, screen, scroll

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Capture Mode")
    static let caseDisplayRepresentations: [IntentCaptureMode: DisplayRepresentation] = [
        .area: "Area",
        .window: "Window",
        .screen: "Screen",
        .scroll: "Scrolling"
    ]
}

struct CaptureScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Take Screenshot"
    static let description = IntentDescription("Start a Still Frame capture in Area, Window, Screen, or Scrolling mode.")
    static let openAppWhenRun = true

    @Parameter(title: "Mode", default: .area)
    var mode: IntentCaptureMode

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let app = AppController.shared else { return .result() }
        switch mode {
        case .area: app.capture.start(.area)
        case .window: app.capture.start(.window)
        case .screen: app.capture.start(.display)
        case .scroll: app.capture.startScrollCapture()
        }
        return .result()
    }
}

struct RecognizeScreenTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Recognize Screen Text (OCR)"
    static let description = IntentDescription("Select an area on screen and copy recognized text or QR codes to the clipboard.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppController.shared?.capture.startOCRCapture()
        return .result()
    }
}

struct CapturePreviousAreaIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Previous Area"
    static let description = IntentDescription("Re-capture the most recently selected Still Frame screen region.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppController.shared?.capture.capturePreviousArea()
        return .result()
    }
}

struct StillframeShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureScreenshotIntent(),
            phrases: ["Capture screenshot with \(.applicationName)", "Take a screenshot with \(.applicationName)"],
            shortTitle: "Take Screenshot",
            systemImageName: "viewfinder"
        )
        AppShortcut(
            intent: RecognizeScreenTextIntent(),
            phrases: ["Recognize text with \(.applicationName)", "Copy screen text with \(.applicationName)"],
            shortTitle: "Recognize Text",
            systemImageName: "text.viewfinder"
        )
        AppShortcut(
            intent: CapturePreviousAreaIntent(),
            phrases: ["Capture previous area with \(.applicationName)"],
            shortTitle: "Previous Area",
            systemImageName: "arrow.counterclockwise.circle"
        )
    }
}
