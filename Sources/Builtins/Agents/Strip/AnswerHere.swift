// Answering a chat that asks without going to it, with the strip's card: over the pane in front, or at a web page
// beside the chat's row, or under its name at the top.
import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// Answers the chats that ask where the user is (`Workbench.answerHere`), with the card the strip shows behind other
/// apps (`StripCard`): over the pane in front for ⇧⌘U and Needs You, and beside its row or name for a chat that asks
/// while the user is at a web page. One card at a time: it counts the chats that ask (those asking the same permission
/// share one card, `SameQuestion`), ‹ › and ⇧⌘U step through them, and answering one shows the next. It goes once none
/// asks, on ⎋ or Later (nothing is marked read), or, over a pane, on a click anywhere else.
///
/// Beside its row the card came by itself. So it leaves the keys where the user types, stays through their clicks on
/// the page, and is there again when they come back from another app.
@MainActor
final class AnswerHere {
    private let app: AppModel
    private(set) var card: StripCard?
    /// Where the card stands: at the top of the pane, centred, as the find bar does, or beside a chat's row or name.
    private var place = AnswerPlace.pane(.zero)
    var isBeside: Bool { if case .beside = place { true } else { false } }
    /// The questions (`key`) answered, which their chats go on showing until the agents move on, and those put off with
    /// Later, which don't come by themselves again.
    private var answered: Set<String> = [], putOff: Set<String> = []
    /// The chats the user took one by one, with the question they asked then (`SameQuestion`).
    private var apart: [String: String] = [:]
    private var watchers: [Any] = []
    private var tracking: NSObject?
    /// The window that had the keys before the card took them, which gets them back.
    private weak var keyBefore: NSWindow?

    init(_ app: AppModel) { self.app = app }

    /// The chats the card answers, oldest question first: those waiting on a permission or on answers to click, and
    /// with `inWords` those that ask in words too, which are gone to from the card. Not the chat on screen (its pane
    /// shows the question), nor a question already answered here.
    static func asking(
        _ sessions: [Session], onScreen: String?, answered: Set<String>, inWords: Bool = false
    ) -> [Session] {
        sessions.filter { s in
            s.status == .waiting && (inWords || StripCardKind.of(s) != .look) && TabURI.session(s.id) != onScreen
                && !answered.contains(key(s))
        }.sorted { ($0.since) < ($1.since) }
    }

    /// A chat's question. The same words asked later are another one.
    static func key(_ s: Session) -> String { "\(StripModel.key(s))|\(s.summary)" }

    /// The waiting chats as the card counts them: a group asking the same permission is one place.
    private var places: [[Session]] {
        let shown = app.sessions.filter {
            ($0.isBotChat || app.worktree($0.worktreeId).map { !$0.archived } == true)
                && !(isBeside && Mutes.isMuted($0, in: app))
        }
        let asking = Self.asking(
            shown, onScreen: app.workbench.focusedTab, answered: isBeside ? answered.union(putOff) : answered,
            inWords: isBeside)
        return SameQuestion.places(asking, project: { [app] in app.worktree($0.worktreeId)?.repoId }, apart: apart)
    }

    /// Opens the card on `session`, and returns false when the card can't answer it. With a card over the pane up, ⇧⌘U
    /// steps to the next question. One beside its row comes over the pane then, with the keys.
    func open(_ session: Session, at asked: AnswerPlace) -> Bool {
        var place = asked
        if case .clicked(let side) = asked {
            place = .beside(side)
            if card != nil, isBeside, places.contains(where: { $0.contains { $0.id == session.id } }) {
                show(session)   // in the place of the one that came by itself
                return true
            }
        }
        if case .beside = place { putOff.remove(Self.key(session)) }   // its reminder is due
        if card != nil {
            if case .beside = place { return SameQuestion.place(of: session.id, in: places) != nil }
            guard isBeside else {
                step(1)
                return true
            }
            close()
        }
        self.place = place
        guard SameQuestion.place(of: session.id, in: places) != nil else { return false }
        keyBefore = NSApp.keyWindow
        watch()
        show(session)
        return true
    }

    private func show(_ session: Session) {
        let all = places, index = SameQuestion.place(of: session.id, in: all) ?? 0
        card?.close()
        let made = StripCard(
            session, app: app, fullScreen: true, position: (index + 1, all.count),
            group: all.indices.contains(index) ? all[index] : [], quiet: isBeside,
            step: { [weak self] by in self?.step(by) }, onEnd: { [weak self] end in self?.ended(end) })
        card = made
        app.workbench.answering = session.id
        switch place {
        case .pane(let pane):
            made.show(by: NSRect(x: pane.minX, y: pane.maxY, width: pane.width, height: 0), in: pane, at: .top)
        case .beside(let side), .clicked(let side):
            made.show(
                beside: app.workbench.sideOnScreen(session.id) ?? side, over: app.workbench.mainWindow)
        }
        made.count(index + 1, of: all.count)
    }

    private func step(_ by: Int) {
        let all = places
        guard let id = card?.session, all.count > 1 else { return }
        let index = SameQuestion.place(of: id, in: all) ?? 0
        show(all[(index + by + all.count) % all.count][0])
    }

    /// An answer shows the next question. One by One shows the group's chats in cards of their own.
    private func ended(_ end: StripCard.End) {
        guard let card else { return close() }
        switch end {
        case .answered: answered.formUnion(card.members.map(Self.key))
        case .apart:
            for s in card.members { apart[s.id] = s.summary }
            if let lead = app.session(card.session) { return show(lead) }
        case .later:
            putOff.formUnion(card.members.map(Self.key))
            return close()
        case .left: return close()
        }
        if let next = places.first?.first { show(next) } else { close() }
    }

    /// Follows the chats while the card is up: a question answered elsewhere (in its terminal, a banner, the phone)
    /// gives way to the next one, another question from the same chat takes its place, and the count follows.
    private func refresh() {
        guard let card else { return }
        let all = places
        if let index = SameQuestion.place(of: card.session, in: all),
            let now = all[index].first(where: { $0.id == card.session })
        {
            guard now.summary == card.question else { return show(now) }
            card.count(index + 1, of: all.count)
            card.regroup(all[index])
        } else if let first = all.first?.first {
            show(first)
        } else {
            close()
        }
    }

    private func watch() {
        let owner = NSObject()
        tracking = owner
        track(owner: owner, now: false) { [app] in
            Values(app.sessions, app.workbench.focusedTab)
        } changed: { [weak self] _ in
            self?.refresh()
        }
        guard isBeside else {
            watchers = [WentOn { [weak self] in self?.close() }]
            return
        }
        // A window says it updated after each event, so the card goes along when the list or the window changes.
        watchers = [
            heard(NSApplication.didResignActiveNotification) { $0.stepAside() },
            heard(NSApplication.didBecomeActiveNotification) { $0.comeBack() },
            heard(NSWindow.didUpdateNotification, from: app.workbench.mainWindow) { $0.follow() }
        ]
    }
    private func heard(
        _ name: Notification.Name, from object: Any? = nil, _ then: @escaping @MainActor (AnswerHere) -> Void
    ) -> Any {
        NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self.map(then) }   // queue: .main
        }
    }

    /// With another app in front, the agents' strip over it says who asks.
    private func stepAside() {
        card?.close()
        card = nil
        app.workbench.answering = nil
    }
    private func comeBack() {
        guard card == nil else { return }
        if let first = places.first?.first { show(first) } else { close() }
    }
    private func follow() {
        guard let card, let side = app.workbench.sideOnScreen(card.session) else { return }
        card.follow(side, in: app.workbench.mainWindow)
    }

    func close() {
        card?.close()
        card = nil
        app.workbench.answering = nil
        tracking = nil
        watchers.compactMap { $0 as? NSObjectProtocol }.forEach(NotificationCenter.default.removeObserver)
        watchers = []
        // The keys go back to the window the card took them from, unless a click or Go to Chat gave them elsewhere.
        if NSApp.keyWindow == nil || NSApp.keyWindow is StripPanel { keyBefore?.makeKey() }
        keyBefore = nil
    }
}

/// Says when the user went on: a click in Kelp outside the strip's cards, or Kelp going behind another app. A card over
/// the window goes then, as a popover would.
@MainActor
final class WentOn {
    private var click: Any?
    private var away: NSObjectProtocol?

    init(_ then: @escaping @MainActor () -> Void) {
        click = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            if !(event.window is StripPanel) { then() }
            return event
        }
        away = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { then() }   // queue: .main
        }
    }
    isolated deinit {
        if let click { NSEvent.removeMonitor(click) }
        if let away { NotificationCenter.default.removeObserver(away) }
    }
}
