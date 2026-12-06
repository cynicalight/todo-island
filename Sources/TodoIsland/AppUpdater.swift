import AppKit
import Observation
import Sparkle

/// Sparkle auto-updates. The feed and the EdDSA public key come from Info.plist
/// (`SUFeedURL`, `SUPublicEDKey`); `scripts/release.sh` produces the signed appcast.
@MainActor
@Observable
final class AppUpdater {
    @ObservationIgnored private let userDriverDelegate = ForegroundUpdateAlerts()
    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// False while a check or an install is already running.
    private(set) var canCheck = false

    var automaticallyChecks: Bool {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    init() {
        // Sparkle keeps a weak reference to the delegate; this object owns it.
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: userDriverDelegate
        )
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
        }
    }

    func checkForUpdates() {
        // An agent app (LSUIElement) isn't active by default, so Sparkle's window would open behind others.
        NSApp.activate()
        controller.checkForUpdates(nil)
    }
}

/// TodoIsland is an agent app (LSUIElement) that is rarely active, so an alert from a scheduled
/// check would open behind other windows. Activating the app first brings it to the front.
private final class ForegroundUpdateAlerts: NSObject, SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard handleShowingUpdate, !state.userInitiated else { return }
        MainActor.assumeIsolated { NSApp.activate() }
    }
}
