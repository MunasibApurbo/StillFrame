import AppKit
import SwiftUI

/// Only these fields enter the clipboard. Never include a username, a file
/// path, device identifiers, preferences, window titles or log contents.
public enum SuiteDiagnostics {
    public static func summary(app: String, info: [String: Any], os: OperatingSystemVersion) -> String {
        let version = info["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info["CFBundleVersion"] as? String ?? "unknown"
        return "\(app) \(version) (build \(build))\nmacOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }

    static func releasePage(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

public struct SuiteSupportMenu: View {
    private let app: String
    private let privacy: String
    @State private var showingPrivacy = false
    @State private var unavailable = false
    public init(app: String, privacy: String) {
        self.app = app
        self.privacy = privacy
    }

    public var body: some View {
        Menu("Support") {
            Button("Copy Version Details") {
                let details = SuiteDiagnostics.summary(app: app, info: Bundle.main.infoDictionary ?? [:],
                                                       os: ProcessInfo.processInfo.operatingSystemVersion)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(details, forType: .string)
            }
            Button("Show Diagnostic Reports in Finder") {
                let directory = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
                unavailable = !FileManager.default.fileExists(atPath: directory.path) || !NSWorkspace.shared.open(directory)
            }
            Button("Privacy") { showingPrivacy = true }
            if let url = SuiteDiagnostics.releasePage(Bundle.main.infoDictionary?["SuiteReleasePage"]) {
                Divider()
                Link("Releases", destination: url.appendingPathComponent("releases"))
                Link("Report a Problem", destination: url.appendingPathComponent("issues/new/choose"))
                Link("Privacy and Uninstall", destination: url.appendingPathComponent("blob/main/HELP.md"))
            }
        }
        .controlSize(.small)
        .fixedSize()
        .help("Version details, local diagnostic reports and privacy")
        .alert("\(app) privacy", isPresented: $showingPrivacy) {
            Button("OK") {}
        } message: { Text(privacy) }
        .alert("Diagnostic reports are unavailable", isPresented: $unavailable) {
            Button("OK") {}
        } message: { Text("Open Console and select Crash Reports.") }
    }
}

/// One-way import for a signed build replacing a local app ID. Never erase
/// local preferences or import permission, login, automation or hardware state.
public enum SuitePreferenceImport {
    public static func migrate(from source: String, keys: Set<String>,
                               destination: String? = Bundle.main.bundleIdentifier,
                               defaults: UserDefaults = .standard) {
        guard let destination, destination != source else { return }
        var current = defaults.persistentDomain(forName: destination) ?? [:]
        let marker = "suite.imported." + source
        guard current[marker] == nil, let old = defaults.persistentDomain(forName: source) else { return }
        for key in keys.union([GlassKeys.style, GlassKeys.appearance]) where current[key] == nil {
            if let value = old[key] { current[key] = value }
        }
        current[marker] = true
        defaults.setPersistentDomain(current, forName: destination)
    }
}
