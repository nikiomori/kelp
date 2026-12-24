import AppKit
import Core
import DesignKit
@preconcurrency import UserNotifications

extension Notifier {
    /// Posts a banner when a terminal's long command ends while Kelp isn't in front ("make test failed"). The settings
    /// for finished and failed agents apply, with the command's run as the turn, and so does a muted row.
    func commandEnded(_ session: Session, _ old: Session?) {
        guard !NSApp.isActive, session.endsLongCommand(after: old), let command = session.shellCommand,
            let ended = command.ended, !Mutes.isMuted(session, in: app)
        else { return }
        let status: AgentStatus = session.commandMark == .error ? .error : .done
        guard rule.level(status, turn: ended.timeIntervalSince(command.started)) != .off else { return }
        let wt = app.worktree(session.worktreeId)
        let place = [app.arrangement.profile(of: session)?.title, app.projectName(wt?.repoId), app.groupName(wt)]
            .compactMap { $0 }.joined(separator: " · ")
        let (title, body) = Self.commandBanner(command, place: place, name: app.catalog.displayName(session))
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound(status)
        content.userInfo = ["session": session.id]
        // Clears from Notification Center once the tab is seen (`clearSeen` goes by the status at the end).
        let rid = "\(session.id)-\(command.started.timeIntervalSince1970)-\(session.status.rawValue)"
        let app = self.app
        deliver(rid, content, action: (String(localized: "Show"), { app.workbench.focus(session: session.id) }))
        posted[session.id] = rid
        NSApp.requestUserAttention(.informationalRequest)
    }

    /// Tells a terminal's news from its program, a desktop notification (OSC 9, 777 or 99) or a done report, as a
    /// finished chat's is told: "<its name> finished", its line below. A chat's comes with its change of status.
    func programTold(_ session: Session, _ old: Session?) {
        if Self.tells(session, after: old) { tell(session, turn: nil) }
    }

    /// Whether this record is a terminal's new news from its program: done and unread with a line, which is new, or
    /// news again since `old`.
    static func tells(_ session: Session, after old: Session?) -> Bool {
        guard session.isTerminal, session.status == .done, session.unread, !session.summary.isEmpty else {
            return false
        }
        return old?.status != .done || old?.summary != session.summary || old?.unread == false
    }

    /// The banner's title and body for an ended command, `place` being its project and workspace: "make test failed",
    /// "Exit 2 after 3m, in Kelp · Fix login redirect", its time worded as an agent's turn is (`HoverCard`,
    /// `AgentWork`). A line the shell didn't say goes by the tab's `name`.
    static func commandBanner(_ command: ShellCommand, place: String, name: String) -> (title: String, body: String) {
        let line = command.line.isEmpty ? name : command.line
        let span = shortSpan((command.ended ?? command.started).timeIntervalSince(command.started), smallest: .second)
        let failed = command.mark == .error, exit = command.exit ?? 0
        let title = failed ? String(localized: "\(line) failed") : String(localized: "\(line) finished")
        let body =
            place.isEmpty
            ? (failed ? String(localized: "Exit \(exit) after \(span)") : String(localized: "After \(span)"))
            : (failed
                ? String(localized: "Exit \(exit) after \(span), in \(place)")
                : String(localized: "After \(span), in \(place)"))
        return (title, body)
    }
}
