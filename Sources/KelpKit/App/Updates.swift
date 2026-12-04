import AppKit
import DesignKit
import Sparkle

/// An update that Sparkle downloaded by itself and has ready to go. Nothing interrupts the user: `UpdatePill` and the
/// Kelp menu offer it, a click installs it and relaunches, and an ordinary quit installs it too.
@MainActor
@Observable
final class Updates: NSObject {
    struct Ready: Equatable { var version: String, notes: URL? }

    private(set) var ready: Ready?
    /// Sparkle's controller, made by the app delegate. It is nil in a build without a feed (a debug build, Kelp Dev).
    @ObservationIgnored weak var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var installNow: (() -> Void)?
    /// Whether the user asked for the check under way (Check Now), which then answers with a banner.
    @ObservationIgnored private var asked = false
    @ObservationIgnored private let defaults: UserDefaults
    private static let versionKey = "update.version", notesKey = "update.notes"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Keeps the ready update, and records it for the next launch, which may be this update's. However the update got
    /// installed, that launch then says so.
    func arrived(_ update: Ready, install: @escaping () -> Void) {
        ready = update
        installNow = install
        defaults.set(update.version, forKey: Self.versionKey)
        defaults.set(update.notes?.absoluteString, forKey: Self.notesKey)
    }

    /// Returns the update this launch installed, only once. A newer download than the one that got installed waits for
    /// its own launch.
    func installed(current: String) -> Ready? {
        guard defaults.string(forKey: Self.versionKey) == current else { return nil }
        defer {
            defaults.removeObject(forKey: Self.versionKey)
            defaults.removeObject(forKey: Self.notesKey)
        }
        return Ready(version: current, notes: defaults.string(forKey: Self.notesKey).flatMap(URL.init(string:)))
    }

    func sayInstalled() {
        guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            let update = installed(current: current)
        else { return }
        Banner.show(
            String(localized: "Kelp updated to \(current)"),
            action: update.notes.map { url in
                (String(localized: "What’s New"), { @MainActor in PreviewLinks.openOutside(url) })
            })
    }

    /// Checks for an update because the user asked (Check Now, Check for Updates), and answers in a banner, not in
    /// Sparkle's windows: Kelp is up to date, or the update is downloading and the pill will say when it's ready. With
    /// background downloads off, an update found is offered by Sparkle, as before.
    func check() {
        guard let controller, !controller.updater.sessionInProgress else {
            controller?.checkForUpdates(nil)   // an update is on its way or ready: Sparkle says where it is, as before
            return
        }
        asked = true
        if controller.updater.automaticallyDownloadsUpdates {
            controller.updater.checkForUpdatesInBackground()
        } else {
            controller.updater.checkForUpdateInformation()
        }
    }

    /// What a check the user asked for found: `version` is the update's, nil when there is none. With background
    /// downloads off, Sparkle offers the update once the check is over (`finished`).
    private func found(_ version: String?) {
        guard asked else { return }
        if version != nil, controller?.updater.automaticallyDownloadsUpdates == false {
            offer = true
            return
        }
        asked = false
        Banner.show(Self.answer(found: version, current: Self.current))
    }
    @ObservationIgnored private var offer = false

    /// The end of a check the user asked for: an update to offer goes to Sparkle, as before, and a failure says why.
    private func finished(_ failure: NSError?) {
        guard asked else { return }
        asked = false
        if offer {
            offer = false
            controller?.checkForUpdates(nil)
        } else if let failure {
            Banner.show(
                String(localized: "Couldn’t check for updates: \(failure.localizedDescription)"), style: .error)
        }
    }

    /// The banner's words for what a check found: `found` is the update's version, nil when Kelp is up to date.
    static func answer(found: String?, current: String) -> String {
        guard let found else { return String(localized: "Kelp is up to date: \(current) is the newest.") }
        return String(localized: "Kelp \(found) is downloading. The pill says when it’s ready.")
    }
    private static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Kelp"
    }

    /// Relaunches into the update, and unsaved files ask first, as for any quit. Without permission to run in the
    /// background, macOS ends the agents with the app, so the user must agree to that first.
    func install(_ app: AppModel) async {
        if app.sessions.contains(where: { $0.status != .exited }), await BackgroundItem.blocked, await !agentsMayEnd() {
            return
        }
        AppDelegate.quitChosen = true
        installNow?()
    }

    private func agentsMayEnd() async -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Updating ends running agents")
        alert.informativeText = String(
            localized: "Kelp isn’t allowed to run in the background, so macOS ends its agents when it quits.")
        alert.addButton(withTitle: String(localized: "Later"))   // Return keeps the agents running
        alert.addButton(withTitle: String(localized: "Open Login Items"))
        alert.addButton(withTitle: String(localized: "Update Anyway")).hasDestructiveAction = true
        switch await runSheet(alert) {
        case .alertSecondButtonReturn:
            BackgroundItem.openSettings()
            return false
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
}

extension Updates: SPUUpdaterDelegate {
    /// Called when an update is downloaded and unpacked. Answering true holds the update here until the block runs,
    /// and Sparkle looks for no newer one meanwhile. The block may run again after a quit that unsaved files cancelled.
    nonisolated func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock install: @escaping () -> Void
    ) -> Bool {
        let update = Ready(version: item.displayVersionString, notes: item.fullReleaseNotesURL)
        nonisolated(unsafe) let install = install
        MainActor.assumeIsolated { arrived(update) { install() } }   // Sparkle calls its delegate on the main thread
        return true
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { found(version) }   // Sparkle calls its delegate on the main thread
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { found(nil) }   // Sparkle calls its delegate on the main thread
    }

    nonisolated func updater(
        _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?
    ) {
        let failure = error.map { $0 as NSError }.flatMap { $0.code == Int(SUError.noUpdateError.rawValue) ? nil : $0 }
        MainActor.assumeIsolated { finished(failure) }   // Sparkle calls its delegate on the main thread
    }
}
