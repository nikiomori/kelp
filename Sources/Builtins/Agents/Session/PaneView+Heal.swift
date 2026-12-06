import Core
import DesignKit
import Foundation
import KelpKit

/// A terminal on an SSH host whose connection dropped attaches again by itself while `HostHeal` says so (the Mac woke
/// or the network came back), if it is on screen: at most `HostHeal.tries` times, each when its turn comes. Its bar
/// says so meanwhile; after the last failed try it offers Reconnect, as before.
extension PaneView {
    /// A pane's tries in one round: which round, how many it made, and the one waiting for its turn.
    struct Heal {
        var round = 0, tries = 0
        var due: Task<Void, any Error>?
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

    /// Called as the pane settles: a terminal on screen whose host dropped waits for its turn to attach again.
    func healIfDue(_ session: Session?) {
        let rounds = HostHeal.of(app)
        guard let session, session.connectionLost, !attached, window != nil, rounds.isOpen, host(session) != nil
        else { return }
        if heal.round != rounds.round {
            heal.due?.cancel()
            heal = Heal(round: rounds.round)
        }
        guard heal.due == nil, heal.tries < HostHeal.tries else { return }
        let wait = rounds.slot()
        heal.due = Task { [weak self] in
            try await Task.sleep(for: .seconds(wait))   // cancelled when a new round takes its place
            self?.healNow()
        }
    }

    /// A try: the pane attaches again, as Reconnect does, if it still lost its host and is on screen.
    private func healNow() {
        heal.due = nil
        if let session = app.session(sessionId), session.connectionLost, !attached, window != nil {
            heal.tries += 1
            reattach(session)
        }
        settle()
    }

    /// Whether the pane reconnects by itself now: a try waits for its turn, or one went and the record doesn't say yet
    /// whether it reached the host.
    var healing: Bool { heal.due != nil || attached && heal.tries > 0 }

    /// The bar's words for a session whose host dropped: "Reconnecting to devbox…" while it reconnects by itself.
    func lostWords(_ session: Session?) -> String {
        guard healing, let host = session.flatMap({ host($0) }) else {
            return String(localized: "Connection lost")
        }
        return Self.healWords(host: host, cause: HostHeal.of(app).cause)
    }

    static func healWords(host: String, cause: HostHeal.Cause) -> String {
        switch cause {
        case .wake: String(localized: "Reconnecting to \(host)… (after the Mac woke)")
        case .network: String(localized: "Reconnecting to \(host)…")
        }
    }
}
