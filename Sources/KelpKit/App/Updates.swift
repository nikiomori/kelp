import AppKit
import DesignKit
import Sparkle

/// An update that Sparkle downloads by itself and has ready to go. Nothing interrupts the user: `UpdatePill` and the
/// Kelp menu offer it, a click installs it and relaunches, and an ordinary quit installs it too. A user who asked for
/// it (Check Now, Check for Updates) is told all the way: that it's downloading, then that it's ready or why not.
@MainActor
@Observable
@_spi(Window) public final class Updates: NSObject {
    @_spi(Window) public struct Ready: Equatable {
        package var version: String, notes: URL?
        package init(version: String, notes: URL?) { (self.version, self.notes) = (version, notes) }
    }

    /// An update on its way: `size` is its download's, in bytes.
    struct Coming: Equatable {
        var version: String, size: Int64
        var megabytes: String { size.formatted(.byteCount(style: .file)) }
    }
    /// What a user who asked is told.
    enum Answer: Equatable {
        case upToDate, downloading(Coming), ready(Ready)
        /// `updating` is false when the check itself failed.
        case failed(String, updating: Bool)
    }

    package private(set) var ready: Ready?
    /// The update being downloaded and unpacked in the background, until it's `ready` or fails.
    private(set) var coming: Coming?
    /// Sparkle's controller, made by the app delegate. It is nil in a build without a feed (a debug build, Kelp Dev).
    @ObservationIgnored package weak var controller: SPUStandardUpdaterController?
    /// The app to restart from the banner, set with the controller.
    @ObservationIgnored package weak var app: AppModel?
    @ObservationIgnored private var installNow: (() -> Void)?
    /// Whether the user waits for an answer: they asked for the check under way, or clicked to install.
    @ObservationIgnored private var asked = false
    /// Whether Sparkle's own window offers the update found, as it does with background downloads off.
    @ObservationIgnored private var offer = false
    /// Counts the answers shown, so each takes the place of the one before.
    private var answers = 0
    /// Shows an answer, as a banner unless a test listens.
    @ObservationIgnored lazy var tell: (Answer) -> Void = { [weak self] in self?.show($0) }
    @ObservationIgnored private let defaults: UserDefaults
    private static let versionKey = "update.version", notesKey = "update.notes"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Keeps the ready update, and records it for the next launch, which may be this update's. However the update got
    /// installed, that launch then says so.
    package func arrived(_ update: Ready, install: @escaping () -> Void) {
        coming = nil
        ready = update
        installNow = install
        defaults.set(update.version, forKey: Self.versionKey)
        defaults.set(update.notes?.absoluteString, forKey: Self.notesKey)
        if asked {
            asked = false
            tell(.ready(update))
        }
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

    package func sayInstalled() {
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
    /// Sparkle's windows. With background downloads off, an update found is offered by Sparkle. An update already on
    /// its way or ready is the answer: Sparkle does nothing when asked again then.
    package func check() {
        if let ready { return tell(.ready(ready)) }
        asked = true
        if let coming { return tell(.downloading(coming)) }
        guard let controller else { return }
        let updater = controller.updater
        if updater.sessionInProgress {
            // Either Sparkle's window is up and comes to the front, or a scheduled check is under way and answers.
            guard updater.canCheckForUpdates else { return }
            asked = false
            controller.checkForUpdates(nil)
        } else if updater.automaticallyDownloadsUpdates {
            updater.checkForUpdatesInBackground()
        } else {
            updater.checkForUpdateInformation()
        }
    }

    /// What a check found. `downloads` is false when Sparkle offers the update in its window.
    func found(_ any: Bool, downloads: Bool) {
        if coming != nil {   // downloaded, but it needs a password to install: Sparkle's window takes over from here
            coming = nil
            asked = false
        } else if asked, !any {
            asked = false
            tell(.upToDate)
        } else if asked, !downloads {
            offer = true
        }
    }

    /// Keeps the update whose background download begins. Sparkle dates its last check when the check starts, and waits
    /// a day from then. A quit loses the download, so the date goes until the download ends (Sparkle writes it again),
    /// and the next launch starts over at once.
    func downloading(_ update: Coming) {
        coming = update
        defaults.removeObject(forKey: "SULastCheckTime")
        if asked { tell(.downloading(update)) }
    }

    /// The end of a check, its download and its install, which comes only when nothing more will: an update that was
    /// ready no longer is. Answers whether Sparkle has an update to offer in its window.
    func finished(_ failure: String?) -> Bool {
        defer { (asked, offer, coming, ready, installNow) = (false, false, nil, nil, nil) }
        if ready != nil { Quitting.isChosen = false }   // the click to install quits nothing now
        if asked, !offer, let failure { tell(.failed(failure, updating: coming != nil || ready != nil)) }
        return offer
    }

    /// Why an update failed, with what to do about it where Sparkle knows. A download's own error says only to try
    /// later, and the one under it says why.
    nonisolated static func reason(_ error: NSError) -> String? {
        let silent = [SUError.noUpdateError, .installationCanceledError].map { Int($0.rawValue) }
        if error.domain == SUSparkleErrorDomain, silent.contains(error.code) { return nil }
        if error.code == Int(SUError.downloadError.rawValue),
            let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError
        {
            return cause.localizedDescription
        }
        return [error.localizedDescription, error.localizedRecoverySuggestion].compactMap(\.self).joined(separator: " ")
    }

    /// Shows an answer in a banner in place of the one before. What takes a while stays until it's over.
    private func show(_ answer: Answer) {
        answers += 1
        let number = answers
        let text = Self.words(answer, current: Self.current)
        switch answer {
        case .upToDate: Banner.show(text)
        case .downloading:
            Banner.show(text, stays: true, while: { [weak self] in self?.coming != nil && self?.answers == number })
        case .ready:
            Banner.show(
                text, style: .done,
                action: (String(localized: "Restart to Update"), { [weak self] in self?.restart() }), stays: true,
                while: { [weak self] in self?.ready != nil && self?.answers == number })
        case .failed:
            Banner.show(
                text, style: .error, action: (String(localized: "Try Again"), { [weak self] in self?.check() }))
        }
    }

    private func restart() {
        guard let app else { return }
        Task { await install(app) }
    }

    static func words(_ answer: Answer, current: String) -> String {
        switch answer {
        case .upToDate: String(localized: "Kelp is up to date: \(current) is the newest.")
        case .downloading(let update):
            String(
                localized: """
                    Kelp \(update.version) is downloading (\(update.megabytes)). \
                    Keep Kelp open until it offers to restart.
                    """)
        case .ready(let update): String(localized: "Kelp \(update.version) is ready.")
        case .failed(let why, updating: false): String(localized: "Couldn’t check for updates: \(why)")
        case .failed(let why, updating: true): String(localized: "Couldn’t update Kelp: \(why)")
        }
    }
    private static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Kelp"
    }

    /// Relaunches into the update, and unsaved files ask first, as for any quit. Without permission to run in the
    /// background, macOS ends the agents with the app, so the user must agree to that first.
    package func install(_ app: AppModel) async {
        if app.sessions.contains(where: { $0.status != .exited }), await BackgroundItem.blocked, await !agentsMayEnd() {
            return
        }
        Quitting.isChosen = true
        asked = true   // a failure from here on is the user's to know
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
    public nonisolated func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock install: @escaping () -> Void
    ) -> Bool {
        let update = Ready(version: item.displayVersionString, notes: item.fullReleaseNotesURL)
        nonisolated(unsafe) let install = install
        MainActor.assumeIsolated { arrived(update) { install() } }   // Sparkle calls its delegate on the main thread
        return true
    }

    public nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        // Sparkle calls its delegate on the main thread
        MainActor.assumeIsolated { found(true, downloads: updater.automaticallyDownloadsUpdates) }
    }

    public nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        // Sparkle calls its delegate on the main thread
        MainActor.assumeIsolated { found(false, downloads: updater.automaticallyDownloadsUpdates) }
    }

    public nonisolated func updater(
        _ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest
    ) {
        let update = Coming(version: item.displayVersionString, size: Int64(item.contentLength))
        MainActor.assumeIsolated {   // Sparkle calls its delegate on the main thread
            guard updater.automaticallyDownloadsUpdates else { return }   // Sparkle's window shows the download
            downloading(update)
        }
    }

    public nonisolated func updater(
        _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?
    ) {
        let failure = error.flatMap { Self.reason($0 as NSError) }
        MainActor.assumeIsolated {   // Sparkle calls its delegate on the main thread
            if finished(failure), updateCheck == .updateInformation { controller?.checkForUpdates(nil) }
        }
    }
}
