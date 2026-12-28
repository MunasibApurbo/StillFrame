import AppKit
import SwiftUI

struct SuiteRelease: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]
    struct Asset: Decodable { let name: String }

    static func version(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var result: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(part), String(value) == part else { return nil }
            result.append(value)
        }
        if result.count == 2 { result.append(0) }
        return result
    }

    func available(for repo: String, current: String) throws -> String? {
        let tag = String(tag_name.dropFirst())
        guard !draft, !prerelease, tag_name.first == "v",
              let latest = Self.version(tag), let installed = Self.version(current),
              assets.contains(where: { $0.name == "\(repo)-\(tag).dmg" })
        else { throw URLError(.cannotParseResponse) }
        return installed.lexicographicallyPrecedes(latest) ? tag : nil
    }

    static func repository(_ id: String?) -> String? {
        switch id {
        case "io.github.munasibapurbo.desktudio": return "Desktudio"
        case "io.github.munasibapurbo.stillframe": return "StillFrame"
        default: return nil
        }
    }
}

@MainActor public final class SuiteUpdates: NSObject, ObservableObject {
    public static let shared = SuiteUpdates()
    @Published private(set) var checking = false
    @Published private(set) var version: String?
    @Published var message: String?
    private let repo = SuiteRelease.repository(Bundle.main.bundleIdentifier)
    private var observer: NSObjectProtocol?
    private var manual = false
    static let automatic = "suite.automaticUpdateChecks"

    private override init() {
        super.init()
        if let saved = UserDefaults.standard.string(forKey: "suite.availableVersion"),
           let candidate = SuiteRelease.version(saved),
           let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let installed = SuiteRelease.version(current), installed.lexicographicallyPrecedes(candidate) {
            version = saved
        }
    }

    var releaseURL: URL? {
        guard let repo, let version else { return nil }
        return URL(string: "https://github.com/MunasibApurbo/\(repo)/releases/tag/v\(version)")
    }

    public func addUpdateIfAvailable(to menu: NSMenu) {
        guard let version, releaseURL != nil else { return }
        let item = menu.addItem(withTitle: "Update to \(version)…", action: #selector(openRelease), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
    }

    @objc private func openRelease() {
        if let releaseURL { NSWorkspace.shared.open(releaseURL) }
    }

    public func start() {
        guard repo != nil, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        check()
    }

    func check(manually: Bool = false) {
        guard let repo, let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let url = URL(string: "https://api.github.com/repos/MunasibApurbo/\(repo)/releases/latest") else { return }
        let defaults = UserDefaults.standard
        let last = defaults.double(forKey: "suite.lastUpdateCheck")
        let now = Date().timeIntervalSince1970
        if !manually {
            guard defaults.bool(forKey: Self.automatic), now < last || now - last >= 86400 else { return }
        }
        manual = manual || manually
        guard !checking else { return }
        checking = true
        defaults.set(now, forKey: "suite.lastUpdateCheck")
        Task {
            defer { checking = false; manual = false }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForResource = 15
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            do {
                var request = URLRequest(url: url)
                request.setValue(repo, forHTTPHeaderField: "User-Agent")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.url == url else { throw URLError(.badServerResponse) }
                if http.statusCode == 404 {
                    version = nil
                    defaults.removeObject(forKey: "suite.availableVersion")
                    if manual { message = "No public release yet." }
                    return
                }
                guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
                let release = try JSONDecoder().decode(SuiteRelease.self, from: data)
                version = try release.available(for: repo, current: current)
                defaults.set(version, forKey: "suite.availableVersion")
                if manual && version == nil { message = "You’re up to date." }
            } catch {
                if manual { message = "Couldn’t check GitHub. Try again later." }
            }
        }
    }
}

public struct SuiteUpdateControls: View {
    @ObservedObject private var updates = SuiteUpdates.shared
    @AppStorage(SuiteUpdates.automatic) private var automatic = false
    public init() {}
    public var body: some View {
        if SuiteRelease.repository(Bundle.main.bundleIdentifier) != nil {
            HStack(spacing: Space.s) {
                if let version = updates.version, let page = updates.releaseURL {
                    Link("Get \(version)", destination: page)
                } else {
                    Button(updates.checking ? "Checking…" : "Check Now") { updates.check(manually: true) }
                        .disabled(updates.checking)
                }
                Toggle("Automatic", isOn: $automatic)
                    .toggleStyle(.switch)
                    .help("Check GitHub once a day. You choose when to install.")
                    .onChange(of: automatic) { _, enabled in if enabled { updates.check() } }
            }
            .controlSize(.small)
            .alert("Updates", isPresented: Binding(get: { updates.message != nil }, set: { if !$0 { updates.message = nil } })) {
                Button("OK") { updates.message = nil }
            } message: { Text(updates.message ?? "") }
        }
    }
}
