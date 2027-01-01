import AppKit
import Core
import CoreDatabases
import DesignKit
import KelpKit

extension PaneView {
    /// Shows the question about a database, or a site's login, over the bottom of the terminal.
    func showAskCard(worktree: String) {
        guard askCard == nil else { return }
        let card = DatabaseAskCard(app: app, worktree: worktree)
        askCard = card
        overlay(card)
        // While the agent's row asks for Allow or Deny, the card reads once the change the agent waits on, and shows
        // it if the question is about a database.
        track(owner: card) { [app, sessionId] in
            app.session(sessionId).map { $0.asksPermission ? $0.summary : "" } ?? ""
        } changed: { [weak self, weak card, app, sessionId] question in
            guard !question.isEmpty else { return card?.show(nil) ?? () }
            Task { [weak self, weak card] in
                let runs = await app.quiet(DatabaseActivity(worktreeId: worktree))?.runs ?? []
                let run = DatabaseRun.asked(runs, by: sessionId)
                card?.show(run)
                self?.chat?.model.askedElsewhere = run != nil
            }
        }
        // The card in the same place for the user's login on a site: it too shows and hides itself.
        overlay(LoginAskCard(app: app, session: sessionId))
    }
}
