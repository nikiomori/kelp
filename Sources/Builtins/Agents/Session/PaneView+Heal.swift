import Core
import DesignKit
import Foundation
import KelpKit

/// A terminal on an SSH host whose connection dropped keeps trying to attach again for as long as it is on screen: the
/// first try when its turn comes (`HostHeal.slot`), then 10 s, 30 s and every minute after a try that failed. A try
/// first asks ssh whether the host answers (`HostHeal.ask`). When it doesn't, the terminal stays as it is, and the bar
/// names the host and ssh's reason and counts down to the next try, with Reconnect. When it does, the terminal attaches
/// again, as Reconnect does. A pane out of sight doesn't try: it attaches once when it is shown, as it always has.
/// What the tries say of the host (`Workbench.unreachable`) is what the panes follow, for all its chats at once.
extension PaneView {
    /// A pane's tries since its host dropped.
    @MainActor struct Heal {
        /// The wake or the network's return it follows (`HostHeal.round`).
        var round = 0
        /// The tries made since the host dropped, which set the pause before the next.
        var tries = 0
        /// The try waiting for its turn, then asking ssh, and when it goes.
        var due: Task<Void, any Error>?
        var at: Date?
        /// True while a try asks ssh whether the host answers.
        var asking = false
        /// ssh's words from the last try that couldn't reach the host.
        var reason: String?
        /// The drop the tries are for, by its record's time.
        var lost: Date?
        /// Until a terminal that attached should have woken its session (`HostHeal.patience`).
        let answers = Debounce()
    }

    /// A pane on a host follows the rounds. Nothing listens for a wake before such a pane is made.
    func followHeal(_ session: Session) {
        guard host(session) != nil else { return }
        HostHeal.of(app).watch()
        track(owner: self, now: false) { [app] in
            HostHeal.of(app).round
        } changed: { [weak self] _ in
            self?.settle()
        }
    }

    /// The host of a session in a remote project.
    func host(_ session: Session) -> String? {
        AgentCatalog.host(app.worktree(session.worktreeId))
    }

    /// Whether a terminal asks before it attaches (`healIfDue`): its host is known not to answer.
    func asksFirst(_ session: Session) -> Bool { session.connectionLost && app.workbench.isUnreachable(session) }

    /// Called as the pane settles: a terminal on screen whose host dropped waits for its next try.
    func healIfDue(_ session: Session?, shown: Bool) {
        let rounds = HostHeal.of(app)
        // An attach that ends at once says nothing (libghostty tells of it only after a key press): look again then.
        if attached, session?.connectionLost == true {
            heal.answers.after(rounds.patience + attachedAt.timeIntervalSinceNow) { [weak self] in self?.settle() }
        }
        guard let session, window != nil, host(session) != nil,
            session.connectionLost && !attached || app.workbench.isUnreachable(session)
        else { return stopHealing() }
        if shown || heal.round != rounds.round {   // or the Mac woke, or the network came back: a try soon
            stopHealing()
            (heal.round, heal.tries) = (rounds.round, 0)
        }
        if heal.lost != session.statusAt {   // it dropped again: after a connection that held, the tries start over
            if (session.statusAt ?? .distantPast).timeIntervalSince(attachedAt) >= HostHeal.window {
                (heal.tries, heal.reason) = (0, nil)
            }
            heal.lost = session.statusAt
        }
        guard heal.due == nil else { return }
        let at = Date() + (heal.tries == 0 ? rounds.slot() : rounds.pause(after: heal.tries))
        heal.at = at
        heal.due = Task { [weak self] in
            while at.timeIntervalSinceNow > 0 {   // the bar counts down
                try await Task.sleep(for: .seconds(min(1, at.timeIntervalSinceNow)))
                self?.settle()
            }
            try await self?.healNow()
        }
    }

    private func stopHealing() {
        heal.due?.cancel()
        (heal.due, heal.at, heal.asking) = (nil, nil, false)
    }

    /// A try: asks ssh whether the host answers, and if it does, the pane attaches again, as Reconnect does.
    private func healNow() async throws {
        heal.at = nil
        guard let session = app.session(sessionId), let host = host(session) else { return }
        (heal.asking, heal.tries) = (true, heal.tries + 1)
        settle()
        let answer = await HostHeal.of(app).ask(host)
        if answer?.connected == true { app.workbench.unreachable.remove(host) }
        try Task.checkCancellation()   // shown no more, or the host came back meanwhile
        // One try that failed says little: right after a wake the network is still on its way.
        if answer?.connected == false, heal.tries > 1 { app.workbench.unreachable.insert(host) }
        (heal.due, heal.asking) = (nil, false)
        heal.reason = answer?.error.map(Self.sshWords)
        if answer?.connected == true, let now = app.session(sessionId), now.connectionLost, !attached, window != nil {
            reattach(now)
        }
        settle()
    }

    /// Reconnect on the bar attaches without asking first, the way in to a host that wants a password. The host counts
    /// as reached until the tries say otherwise.
    func reconnect(_ session: Session) {
        if let host = host(session) { app.workbench.unreachable.remove(host) }
        reattach(session)
    }

    /// Whether the terminal of a session whose host dropped shows nothing any more: it attached before the drop, or it
    /// did since and would have woken the session by now.
    func isCutOff(_ session: Session) -> Bool {
        session.statusAt ?? .distantPast > attachedAt
            || attachedAt.timeIntervalSinceNow <= -HostHeal.of(app).patience
    }

    /// Whether the pane reconnects by itself now: its first try waits for its turn, a try asks ssh, or one attached
    /// and the record doesn't say yet whether it reached the host. The bar offers no Reconnect meanwhile.
    var healing: Bool { heal.asking || attached && heal.tries > 0 || heal.due != nil && heal.tries == 0 }

    /// The bar's words for a session whose host dropped: "Reconnecting to devbox…" while it reconnects by itself, and
    /// between tries the host, ssh's reason and the seconds to the next try.
    func lostWords(_ session: Session?) -> String {
        guard let host = session.flatMap({ host($0) }) else { return String(localized: "Connection lost") }
        let rounds = HostHeal.of(app)
        if healing { return Self.healWords(host: host, cause: rounds.isOpen ? rounds.cause : .network) }
        guard let at = heal.at else { return String(localized: "Connection lost") }
        return Self.waitWords(host: host, reason: heal.reason, seconds: Int(at.timeIntervalSinceNow.rounded()))
    }

    static func healWords(host: String, cause: HostHeal.Cause) -> String {
        switch cause {
        case .wake: String(localized: "Reconnecting to \(host)… (after the Mac woke)")
        case .network: String(localized: "Reconnecting to \(host)…")
        }
    }

    /// The words between tries. Without ssh's reason (the host answered, but the terminal didn't attach), the bar
    /// says only that the connection is lost.
    static func waitWords(host: String, reason: String?, seconds: Int) -> String {
        guard let reason else { return String(localized: "Connection lost. Trying again in \(seconds) s.") }
        return String(localized: "Can’t reach \(host): \(reason). Trying again in \(seconds) s.")
    }

    /// ssh's last line, as the bar quotes it: what went wrong, without "ssh:", the host and port it tried, or the
    /// resolver's own words ("ssh: connect to host devbox port 22: Operation timed out" says "Operation timed out").
    static func sshWords(_ line: String) -> String {
        var words = line.trimmingCharacters(in: .whitespaces)
        if words.hasPrefix("ssh: ") { words.removeFirst(5) }
        if let match = words.wholeMatch(of: /connect to host \S+ port \d+: (.+)/) { words = String(match.1) }
        if let match = words.wholeMatch(of: /(Could not resolve hostname \S+): .+/) { words = String(match.1) }
        while words.hasSuffix(".") { words.removeLast() }
        return words
    }
}
