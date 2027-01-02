import AppKit
import Core
import WorkbenchKit

/// Where a chat that asks is answered without going to it, on screen.
package enum AnswerPlace {
    /// Over the pane in front, with the keys: the user asked for it.
    case pane(NSRect)
    /// Beside the chat's row, or under the pill that names it. It comes by itself, so the keys stay where they are.
    case beside(NSRect)
    /// The same by a click on the chat at a page's edge: its question shows, whichever does now.
    case clicked(NSRect)
}

/// ⇧⌘U: the next agent that needs you, or when none does, back to the agent you last prompted.
@MainActor
extension Workbench {
    /// Shows where ⇧⌘U goes (`needingYouTarget`), or beeps when there is nowhere to go. A chat that asks is answered
    /// over the pane in front (`answerHere`), so you stay where you are; finished work, and a question the card can't
    /// answer, are gone to. A chat whose question shows is the next, whichever waits longer.
    package func showNextNeedingAttention() {
        let shown = answering.flatMap(app.session).map { (session: $0, back: false) }
        guard let target = shown ?? needingYouTarget() else {
            NSSound.beep()
            return
        }
        if !target.back, let place = paneInFront, answerHere?(target.session, .pane(place)) == true { return }
        focus(session: target.session.id)
    }

    /// Whether the user sees what the chat asks, in its pane or on the card over the window (`answering`): no macOS
    /// notification repeats it then.
    func seesQuestion(of id: String) -> Bool { isViewing(session: id) || answering == id }

    /// Whether the user is at a web page, or at its video that fills the screen. What finishes then is counted at the
    /// top of the window (`Notifier.saidBesidePage`).
    var isAtPage: Bool { placeInFront && windowInFront() != nil }
    /// Whether the main window is before the user. It isn't while a video fills the screen, which has a Space of its
    /// own.
    var isBeforeUser: Bool { mainWindow.map { windowInFront() === $0 && $0.isOnActiveSpace } == true }
    /// Shows what the chat asks beside its row, or under the pill. False where the user wouldn't see it.
    func asksBeside(_ session: Session) -> Bool {
        guard isBeforeUser, let side = sideOnScreen(session.id) else { return false }
        return answerHere?(session, .beside(side)) == true
    }
    /// Where a chat stands at the main window's side, on screen: its row in the list, or that of what it is folded in.
    /// With the list out of sight, the place under the agents' pill.
    package func sideOnScreen(_ id: String) -> NSRect? {
        guard let main = window, let frame = main.window else { return nil }
        return frame.convertToScreen(main.sidePlace(of: id))
    }

    /// Where the pane in front shows its tab on screen, under its tabs. Nil while no workspace is on screen.
    var paneInFront: NSRect? {
        if placeInFront, let pane = place?.pane, let window = pane.window {
            return window.convertToScreen(pane.convert(pane.bounds, to: nil))
        }
        guard let id = editor?.layout.focusedGroup?.id, let view = editor?.groupViews[id]?.container,
            let window = view.window
        else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    /// Returns the next agent that asked something or finished, after the one in front. When none waits, it is the
    /// agent last prompted (`back`), unless that one is in front, ended, or in a group put away. Nil means nowhere.
    func needingYouTarget() -> (session: Session, back: Bool)? {
        let current = editorInSight?.layout.focusedGroup?.selectedTab.map(\.uri).flatMap {
            TabURI.scheme($0) == "session" ? TabURI.body($0) : nil
        }
        let queue = AttentionQueue(app).sessions
        guard queue.isEmpty else { return AttentionQueue.next(in: queue, after: current).map { ($0, false) } }
        guard let last = lastPrompted.flatMap(app.session), last.id != current, last.status != .exited,
            app.worktree(last.worktreeId).map({ !$0.archived }) == true
        else { return nil }
        return (last, true)
    }

    /// The title of ⇧⌘U's menu item, which names the agent it goes back to when none needs you, as Undo names what
    /// it undoes.
    @_spi(Window) public var needingYouTitle: String {
        guard let target = needingYouTarget(), target.back else { return String(localized: "Show Agent Needing You") }
        let name = app.catalog.displayName(target.session)
        guard let project = app.repo(app.worktree(target.session.worktreeId)?.repoId)?.name else {
            return String(localized: "Back to \(name)")
        }
        return String(localized: "Back to \(name) · \(project)")
    }

    /// Notes a prompt (`lastPrompted`): an agent's turn that began while its tab had the focus.
    func noteTurn(_ session: Session, was old: Session?) {
        if Self.turnBegan(session, was: old), isViewing(session: session.id) { lastPrompted = session.id }
    }

    /// Whether a chat's agent went to work from another state. A session first heard of already working was started
    /// elsewhere (by another agent), not prompted here.
    static func turnBegan(_ session: Session, was old: Session?) -> Bool {
        guard let old, session.isChat, session.isAgent else { return false }
        return session.status == .working && old.status != .working
    }
}
