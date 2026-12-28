import Agents
import AppKit
import Core
import DesignKit
import KelpKit

/// Says once a day which agents on this Mac have a newer version, on a card in the banners' corner that updates them.
/// Closing the card means "not these versions": an agent is offered again when a newer one is out. A card still open
/// when Kelp quits comes back at the next launch. The app has one of these, made as a part when Kelp starts.
@MainActor
final class UpdateNotices {
    static func start(_ app: AppModel) { _ = app.part { UpdateNotices(app: app) } }

    /// What the daemon keeps: the versions the user closed a card on, by agent, and when the agents were last checked
    /// with nothing left to offer (`mark`).
    static let seenKey = "agentUpdates.seen", checkedKey = "agentUpdates.checked"
    private static let day: TimeInterval = 86400, hour: TimeInterval = 3600

    private let app: AppModel
    private var offer: UpdateOffer?
    /// When the agents were last asked, so that coming and going doesn't ask again while this Mac is offline.
    private var asked = Date.distantPast
    /// Whether the last check read every agent's versions.
    private var complete = true
    /// Takes the card away after a time. Nil while no card shows.
    private var leave: (@MainActor (_ after: TimeInterval) -> Void)?

    init(app: AppModel) {
        self.app = app
        // Looked at as the user comes to Kelp, not on a clock: a card is for somebody who is there. A workspace on
        // screen says that there is a window to show it in and that the daemon's state was read.
        track(owner: self) {
            app.connected && app.workbench.workspaceId != nil
        } changed: { [weak self] in
            if $0 { self?.look() }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(look), name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func look() { Task { await check() } }

    static func due(checked: Double?, now: Date = Date()) -> Bool {
        guard let checked else { return true }
        return abs(now.timeIntervalSince1970 - checked) >= day   // a clock set back doesn't put it off
    }

    private var seen: [String: String] {
        guard case .object(let seen)? = app.uiState[Self.seenKey] else { return [:] }
        return seen.compactMapValues(\.string)
    }

    func check(now: Date = Date()) async {
        guard offer == nil, now.timeIntervalSince(asked) > 600, app.settings[SettingKeys.updateNotices], app.connected,
            app.workbench.workspaceId != nil, Self.due(checked: app.uiState[Self.checkedKey]?.number, now: now)
        else { return }
        asked = now
        guard let versions = await app.quiet(AgentsVersions(), timeout: 60),
            versions.contains(where: { $0.latest != nil })   // else this Mac is offline, and it is asked again
        else { return }
        complete = UpdateOffer.complete(versions, agents: app.catalog.all)
        let rows = UpdateOffer.rows(versions, agents: app.catalog.all, seen: seen)
        guard !rows.isEmpty else { return checked() }
        show(UpdateOffer(rows) { [app] in await Self.update($0, app) })
    }

    /// What is kept for a check made `now`: its time, put back when an agent didn't answer so that the next check is
    /// due in an hour.
    static func mark(_ now: Date, complete: Bool) -> Double {
        now.timeIntervalSince1970 - (complete ? 0 : day - hour)
    }

    private func checked() { app.uiState[Self.checkedKey] = .double(Self.mark(Date(), complete: complete)) }

    func show(_ offer: UpdateOffer) {
        let card = UpdateCard(offer: offer, app: app) { [weak self] in self?.openInTerminal($0) }
        leave = Banner.show(
            card, spoken: UpdateCard.title(offer.rows) + ". " + offer.rows.map(\.name).formatted(.list(type: .and))
        ) { [weak self] in self?.closed() }
        guard leave != nil else { return }   // no window can show it: the next check tries again
        self.offer = offer
        offer.ended = { [weak self] in self?.ended($0) }
    }

    private func ended(_ row: UpdateOffer.Row) {
        // The card was closed while its agents updated: only a failure still has something to say.
        if leave == nil, row.state == .failed {
            Banner.show(
                String(localized: "Couldn’t update \(row.name)"), style: .error,
                action: (String(localized: "Open in Terminal"), { [app] in Self.runInTab(row, app) }))
        }
        leaveIfFinished()
    }

    private func openInTerminal(_ row: UpdateOffer.Row) {
        Self.runInTab(row, app)
        offer?.remove(row.id)
        leaveIfFinished()
    }

    /// Lets the card go once every agent is updated, after the time any banner is read in.
    private func leaveIfFinished() {
        guard let offer, offer.finished else { return }
        leave?(offer.rows.isEmpty ? 0 : 4)
    }

    /// The card is gone, closed by the user or finished.
    private func closed() {
        guard let offer else { return }
        var seen = seen
        for row in offer.rows where row.state != .updated { seen[row.id] = row.to }
        app.uiState[Self.seenKey] = .object(seen.mapValues { .string($0) })
        checked()
        leave = nil
        self.offer = nil
    }

    /// Runs the agent's update command and reads its version again, because a command that ended well may have updated
    /// another copy (npm's, beside one from an installer). The command runs with the PATH that finds the agent, so not
    /// in a login shell, which puts Homebrew's folder first: with two npms, it updated the copy that nobody runs.
    static func update(_ row: UpdateOffer.Row, _ app: AppModel) async -> Bool {
        guard await app.quiet(ProcessRun(argv: ["/bin/zsh", "-c", row.command], timeLimit: 900))?.code == 0,
            let printed = await app.quiet(
                ProcessRun(argv: ["/usr/bin/env", row.program, "--version"], timeLimit: 10)),
            let version = AgentManifest.semver(printed.stdout + printed.stderr)
        else { return false }
        return version.compare(row.to, options: .numeric) != .orderedAscending
    }

    private static func runInTab(_ row: UpdateOffer.Row, _ app: AppModel) {
        runInTab(row.command, title: String(localized: "Update \(row.name)"), app)
    }

    /// Runs an agent's own command in a terminal in the workspace on screen, so what it does is in plain sight and can
    /// be answered. Without a chat open to run it beside, the command goes on the clipboard.
    static func runInTab(_ command: String, title: String, in folder: String? = nil, _ app: AppModel) {
        guard let starter = app.workbench.starter else {
            copyText(command)
            Banner.show(String(localized: "Open a chat to run it there — the command is on the clipboard: \(command)"))
            return
        }
        starter.run(command: command, title: title, cwd: folder)
        app.workbench.bringToFront()
    }
}
