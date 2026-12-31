import Foundation
import Observation
import Sparkle

/// Sparkle for the interface: "Check for Updates…" in the menu and in Settings → General.
@MainActor @Observable
final class Updates {
    static let shared = Updates()

    /// Builds without a Sparkle key (local development) do not check for updates.
    let isAvailable = !Bundle.main.isUnconfiguredForUpdates
    /// False while a check or an installation is under way.
    private(set) var canCheck = false
    private(set) var lastCheck: Date?
    var checksAutomatically: Bool {
        didSet { if checksAutomatically != oldValue { controller.updater.automaticallyChecksForUpdates = checksAutomatically } }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    private init() {
        controller = SPUStandardUpdaterController(startingUpdater: isAvailable && Snapshots.requestedDirectory == nil,
                                                  updaterDelegate: nil, userDriverDelegate: nil)
        let updater = controller.updater
        checksAutomatically = updater.automaticallyChecksForUpdates
        lastCheck = updater.lastUpdateCheckDate
        // Sparkle changes both on the main thread. A finished check brings a new date.
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.read() }
            },
            updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.read() }
            },
        ]
    }

    func check() { controller.checkForUpdates(nil) }

    private func read() {
        let updater = controller.updater
        canCheck = updater.canCheckForUpdates
        lastCheck = updater.lastUpdateCheckDate
        if checksAutomatically != updater.automaticallyChecksForUpdates { checksAutomatically = updater.automaticallyChecksForUpdates }
    }
}
