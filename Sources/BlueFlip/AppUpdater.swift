import AppKit
import Combine
import Foundation
import Sparkle

struct AppUpdaterConfiguration: Equatable {
    let bundleIdentifier: String?
    let feedURL: URL?
    let publicEDKey: String?
    let shortVersion: String
    let buildNumber: String

    init(bundle: Bundle = .main) {
        self.init(
            bundleIdentifier: bundle.bundleIdentifier,
            infoDictionary: bundle.infoDictionary ?? [:]
        )
    }

    init(bundleIdentifier: String?, infoDictionary: [String: Any]) {
        self.bundleIdentifier = bundleIdentifier
        if let rawURL = infoDictionary["SUFeedURL"] as? String,
           let parsed = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
           parsed.scheme?.lowercased() == "https",
           parsed.host != nil {
            self.feedURL = parsed
        } else {
            self.feedURL = nil
        }

        if let rawKey = infoDictionary["SUPublicEDKey"] as? String {
            let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            self.publicEDKey = trimmed.isEmpty ? nil : trimmed
        } else {
            self.publicEDKey = nil
        }

        self.shortVersion = (infoDictionary["CFBundleShortVersionString"] as? String) ?? "0.0"
        self.buildNumber = (infoDictionary["CFBundleVersion"] as? String) ?? "0"
    }

    /// True only when running from a bundled app with both an HTTPS appcast URL and a valid 32-byte Ed25519 public key.
    var isConfigured: Bool {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty,
              feedURL != nil,
              let publicEDKey,
              let keyData = Data(base64Encoded: publicEDKey),
              keyData.count == 32 else {
            return false
        }
        return true
    }

    var displayVersion: String {
        "v\(shortVersion) (\(buildNumber))"
    }
}

/// Manages Sparkle 2 automatic and manual update checks for BlueFlip.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    let configuration: AppUpdaterConfiguration
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false

    private let controller: SPUStandardUpdaterController?
    private var cancellables = Set<AnyCancellable>()

    var isConfigured: Bool { configuration.isConfigured }
    var displayVersion: String { configuration.displayVersion }

    private init(bundle: Bundle = .main) {
        let config = AppUpdaterConfiguration(bundle: bundle)
        self.configuration = config

        guard config.isConfigured else {
            self.controller = nil
            return
        }

        let updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.controller = updaterController

        updaterController.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)

        updaterController.updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$automaticallyChecksForUpdates)
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = enabled
    }

    func checkForUpdates() {
        guard let controller else { return }
        // Menu-bar (LSUIElement) apps must activate so Sparkle's update dialog comes to the foreground.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}
