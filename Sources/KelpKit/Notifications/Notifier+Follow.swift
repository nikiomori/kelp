import Core
import UserNotifications

extension Notifier {
    /// Whether a pull request asks the user about something else than before: its state changed, or the manager left
    /// the merge to them.
    static func followAsksAnew(_ session: Session, after old: Session?) -> Bool {
        guard session.followAsks, let now = session.follow else { return false }
        return now.state != old?.follow?.state || now.byManager != old?.follow?.byManager
    }

    /// Posts what a followed pull request waits for, as a question. A click shows the chat.
    func followAsks(_ session: Session) {
        guard rule.level(.waiting, turn: nil) != .off, !Mutes.isMuted(session, in: app), let words = session.followWords
        else { return }
        let content = UNMutableNotificationContent()
        content.title = app.catalog.displayName(session)
        content.subtitle = app.projectName(app.worktree(session.worktreeId)?.repoId) ?? ""
        content.body = words
        content.sound = sound(.waiting)
        content.userInfo = ["session": session.id]
        let id = "follow-\(session.id)"
        alert(id) { [self] in deliver(id, content) }
    }
}
