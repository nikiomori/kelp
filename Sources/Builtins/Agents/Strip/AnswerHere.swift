// Answering a chat that asks over the pane in front, with the strip's card, so the user stays where they are.
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// Answers the chats that ask over the pane in front (`Workbench.answerHere`: ⇧⌘U and Needs You), with the card the
/// strip shows behind other apps (`StripCard`). One card at a time: it counts the chats that ask, ‹ › and ⇧⌘U step
/// through them, and answering one shows the next. It goes once none asks, on ⎋ or Later (nothing is marked read), or
/// on a click anywhere else.
@MainActor
final class AnswerHere {
    private let app: AppModel
    private(set) var card: StripCard?
    /// Where the pane in front shows its tab, on screen. The card stands at its top, centred, as the find bar does.
    private var pane = NSRect.zero
    /// The question answered in each chat, which the chat goes on showing until its agent moves on.
    private var answered: [String: String] = [:]
    private var click: Any?
    private var away: NSObjectProtocol?
    private var tracking: NSObject?
    /// The window that had the keys before the card took them, which gets them back.
    private weak var keyBefore: NSWindow?

    init(_ app: AppModel) { self.app = app }

    /// The chats the card answers, oldest question first: those waiting on a permission or on answers to click. Not
    /// the chat on screen (its pane shows the question), nor a question already answered here.
    static func asking(_ sessions: [Session], onScreen: String?, answered: [String: String]) -> [Session] {
        sessions.filter { s in
            s.status == .waiting && StripCardKind.of(s) != .look && TabURI.session(s.id) != onScreen
                && answered[s.id] != s.summary
        }.sorted { ($0.statusAt ?? $0.createdAt) < ($1.statusAt ?? $1.createdAt) }
    }

    private var queue: [Session] {
        let shown = app.sessions.filter { app.worktree($0.worktreeId).map { !$0.archived } == true }
        return Self.asking(shown, onScreen: app.workbench.focusedTab, answered: answered)
    }

    /// Opens the card on `session` at the top of `pane`, and returns false when the card can't answer it. With the card
    /// up, it steps to the next question instead.
    func open(_ session: Session, in pane: NSRect) -> Bool {
        if card != nil {
            step(1)
            return true
        }
        guard queue.contains(where: { $0.id == session.id }) else { return false }
        self.pane = pane
        keyBefore = NSApp.keyWindow
        watch()
        show(session)
        return true
    }

    private func show(_ session: Session) {
        let all = queue, index = all.firstIndex { $0.id == session.id } ?? 0
        card?.close()
        let made = StripCard(
            session, app: app, fullScreen: false, position: (index + 1, all.count),
            step: { [weak self] by in self?.step(by) }, onEnd: { [weak self] end in self?.ended(end) })
        card = made
        app.workbench.answering = session.id
        made.show(by: NSRect(x: pane.minX, y: pane.maxY, width: pane.width, height: 0), in: pane, at: .top)
        made.count(index + 1, of: all.count)
    }

    private func step(_ by: Int) {
        let all = queue
        guard let id = card?.session, all.count > 1 else { return }
        let index = all.firstIndex { $0.id == id } ?? 0
        show(all[(index + by + all.count) % all.count])
    }

    private func ended(_ end: StripCard.End) {
        guard end == .answered, let card else { return close() }
        answered[card.session] = card.question
        if let next = queue.first { show(next) } else { close() }
    }

    /// Follows the chats while the card is up: a question answered elsewhere (in its terminal, a banner, the phone)
    /// gives way to the next one, another question from the same chat takes its place, and the count follows.
    private func refresh() {
        guard let card else { return }
        let all = queue
        if let index = all.firstIndex(where: { $0.id == card.session }) {
            if all[index].summary == card.question { card.count(index + 1, of: all.count) } else { show(all[index]) }
        } else if let first = all.first {
            show(first)
        } else {
            close()
        }
    }

    /// A click anywhere else in Kelp, or Kelp going behind another app, closes the card, as it would a popover.
    private func watch() {
        click = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if !(event.window is StripPanel) { self?.close() }
            return event
        }
        away = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }   // queue: .main
        }
        let owner = NSObject()
        tracking = owner
        track(owner: owner, now: false, { [app] in app.sessions }) { [weak self] _ in self?.refresh() }
    }

    func close() {
        card?.close()
        card = nil
        app.workbench.answering = nil
        tracking = nil
        if let click { NSEvent.removeMonitor(click) }
        if let away { NotificationCenter.default.removeObserver(away) }
        (click, away) = (nil, nil)
        // The keys go back to the window the card took them from, unless a click or Go to Chat gave them elsewhere.
        if NSApp.keyWindow == nil || NSApp.keyWindow is StripPanel { keyBefore?.makeKey() }
        keyBefore = nil
    }
}
