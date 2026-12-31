// The card over the agent strip, where the user answers one agent's question while Kelp stays behind other apps.
import AppKit
import Core
import DesignKit
import KelpKit

/// A card over the strip that shows one agent's question, so the user can answer it while Kelp stays behind, as from
/// the agent's banner. It takes the keyboard as it opens (⏎ is Allow or Send, ⌘⌫ is Deny, a digit picks an answer,
/// ⎋ closes). It closes as a popover does, on a click anywhere else or a move to another Space.
@MainActor
final class StripCard {
    static let width = Metrics.popoverWide
    /// A card can come up under a click meant for something else, so Allow and the answers to a question take clicks
    /// only after this delay and fill in meanwhile.
    static let arming: TimeInterval = 0.6
    static var armAfter: Duration { .milliseconds(Int(arming * 1000)) }

    /// How the card was left: put off, answered, closed or left for Kelp, or split into one card per chat.
    enum End { case later, answered, left, apart }

    let session: String
    /// The chats the card answers: the one it opened on, or the group asking the very same permission
    /// (`SameQuestion`), oldest first.
    private(set) var members: [Session]
    private let shown: Session
    private var position: (Int, Int)?
    /// The question the card shows, which is the one Allow answers. If the agent asks another question meanwhile, the
    /// strip shows it in a new card.
    let question: String
    let app: AppModel
    let onEnd: (End) -> Void
    /// Steps to the question before (-1) or after (1), for ‹ › in the header. Nil shows no ‹ ›.
    let step: ((Int) -> Void)?
    /// What says which of the waiting questions this is (`count(_:of:)`).
    weak var counter: NSTextField?
    var counted: [NSView] = []
    var arm: Task<Void, Never>?
    /// The agent's words on the card, each with what shows it: they come in the reader's language while it is up.
    var words: [(asked: String, show: (String) -> Void)] = []
    /// When the question on it came: the second click of two on the card before isn't an answer to it.
    var cameAt = Date()
    private var isNew: Bool { Date().timeIntervalSince(cameAt) < Self.arming }
    /// Allow, or a group's Allow All, which takes clicks once armed.
    weak var allow: NSButton?
    /// This Session, when the card offers it (`forSession`), which also takes clicks once armed.
    weak var thisSession: CardButton?
    /// The agent's own answers, when the card lists them, which take clicks once armed too.
    var rows: [NSButton] = []
    /// Sends one chat its answer, and says whether the chat took it: tests say.
    static var choose: @MainActor (AppModel, SessionChoose) async -> Bool = { app, choose in
        await app.call(choose) ?? false
    }
    /// Sends words to an agent, and returns what kept them from it: tests say.
    static var deliver: @MainActor (AppModel, SessionSend) async -> Error? = { app, send in
        do { _ = try await app.get(send) } catch { return error }
        return nil
    }
    private var sending = false, closed = false
    /// Why the reply wasn't sent, under it.
    private(set) var unsent: NSTextField?
    /// Called when a card in a strip behind an edge has grown or shrunk.
    var onResize: (() -> Void)?
    private var panel: StripPanel?
    /// Builds what a card in a strip behind an edge has for a header: the strip's projects (`StripHeads`). Such a card
    /// has no panel of its own: the strip shows its `content`, and says when it goes.
    let heads: (() -> NSView)?
    private(set) var content: NSView?
    /// Whether the card came by itself in Kelp's window (`show(beside:over:)`). It leaves the keys where they are until
    /// a click in its field.
    let quiet: Bool
    /// Whether the card hangs below what it opened by, so it grows downwards when a chat joins.
    private var hangs = false
    private var watchers: [Any] = []
    private var spaces: NSObjectProtocol?

    lazy var reply: NSTextField = {
        let field = NSTextField()
        field.placeholderString = String(localized: "Message to the agent")
        field.font = .ui(TextSize.row)
        field.target = self
        field.action = #selector(send)
        return field
    }()

    /// `position` says which of the waiting questions this is, and out of how many, when more than one waits. `group`
    /// is the chats asking the same as `s`, `s` among them: with two or more, one card answers them all.
    init(
        _ s: Session, app: AppModel, fullScreen: Bool, position: (Int, Int)? = nil, group: [Session] = [],
        quiet: Bool = false, step: ((Int) -> Void)? = nil, heads: (() -> NSView)? = nil,
        onEnd: @escaping (End) -> Void
    ) {
        session = s.id
        question = s.summary
        shown = s
        members = group.count > 1 ? group : [s]
        self.position = position
        self.app = app
        self.onEnd = onEnd
        self.step = step
        self.heads = heads
        self.quiet = quiet
        defer {
            track(owner: self, now: false) {
                AskTold.of(app).said(by: s)
            } changed: { [weak self] in
                self?.tell($0)
            }
        }
        guard heads == nil else {
            content = build(armed: false)
            return
        }
        let made = StripPanel.floating(build(armed: false), radius: Metrics.radiusXL, fullScreen: fullScreen)
        made.takesKeys()
        made.onCancel = { [weak self] in self?.onEnd(.left) }
        panel = made
    }

    var isGroup: Bool { members.count > 1 }
    /// What This Session allows, in words, when the card offers it: one chat's permission whose agent offers to stop
    /// asking for it (`Session.allowsForSession`). A group's card has Allow All alone.
    var forSession: String? { isGroup ? nil : StripModel.forSession(shown) }
    /// The card's width: wider when its answers are three.
    var width: CGFloat {
        forSession != nil ? Metrics.codeCardWidth : heads == nil ? Self.width : StripSide.cardWidth
    }
    /// Its content's distance from its sides.
    var inset: CGFloat { heads == nil ? Metrics.inset : StripSide.inset }
    /// The state of the agent the card was made for.
    var status: AgentStatus { shown.status }

    private func build(armed: Bool) -> NSView {
        let kind = StripCardKind.of(shown)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gapWide
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: inset, bottom: Metrics.inset, right: inset)
        let list = isGroup ? [chats()] : []
        for part in [heads?() ?? header(shown, position: position)] + body(shown, kind, armed: armed) + list + [
            footer(kind, asks: shown.summary, armed: armed)
        ] {
            stack.addArrangedSubview(part)
            part.widthAnchor.constraint(equalToConstant: width - 2 * inset).isActive = true
        }
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        if let (index, count) = position { self.count(index, of: count) }
        return stack
    }

    /// Follows the chats asking the same while the card is up. One that joins is listed and Allow All arms again, so
    /// no chat is allowed unseen, as it does for the next question in the same words. One answered elsewhere leaves
    /// the list, and the last one left has the usual card.
    func regroup(_ group: [Session]) {
        let now = group.count > 1 ? group : group.filter { $0.id == session }
        guard !now.isEmpty else { return }
        guard now.map(\.id) != members.map(\.id) else {
            let isNext = now.map(\.questionId) != members.map(\.questionId)
            members = now
            return isNext ? armAnew() : ()
        }
        let joined = !Set(now.map(\.id)).isSubset(of: members.map(\.id))
        members = now
        arm?.cancel()
        (counter, counted, words) = (nil, [], [])
        guard let panel else {
            content = build(armed: !joined)
            return
        }
        panel.contentView = FloatingCard.ground(build(armed: !joined), radius: Metrics.radiusXL)
        fit()
    }
    /// Gives the card the size of what it says now, from the edge it hangs from.
    private func fit() {
        guard let panel, let content = panel.contentView else { return onResize?() ?? () }
        content.layoutSubtreeIfNeeded()
        var frame = panel.frame
        let size = content.fittingSize
        if hangs { frame.origin.y = frame.maxY - size.height }
        frame.size = size
        panel.setFrame(frame, display: true)
    }

    /// Shows `text`, the agent's own, by `show`: without its Markdown, and in the language the chat is read in, once
    /// that is there.
    func says(_ text: String, _ show: @escaping (String) -> Void) {
        let show = { [shown] in show(shown.plain($0)) }
        words.append((text, show))
        show(AskTold.answer(text, AskTold.of(app).said(by: shown)))
    }
    /// The answers may move under the pointer as their words change, so they arm again.
    private func tell(_ said: [String: String]) {
        for (asked, show) in words { show(AskTold.answer(asked, said)) }
        fit()
        armAnew()
    }

    /// Says that this is question `index` of `count`, without building the card again. With one question, the count and
    /// ‹ › hide.
    func count(_ index: Int, of count: Int) {
        position = (index, count)
        counter?.stringValue = String(localized: "\(index) of \(count)")
        for view in counted { view.isHidden = count < 2 }
    }

    func openInKelp() {
        NSApp.activate()
        app.workbench.focus(session: session)
        onEnd(.left)
    }

    func answer(_ action: String) {
        guard action != "deny" || !isNew else { return }   // the others can't be clicked before (`arming`)
        guard isGroup else {
            Notifications.answer(app, session, action, question: question, questionId: members.first?.questionId)
            return onEnd(.answered)
        }
        // Each chat gets the question it shows, so one that moved on meanwhile is left alone. The first that couldn't
        // be answered comes up in Kelp, not every one.
        let asked = members, app = app
        Task {
            var missed: String?
            for chat in asked {
                let ok = await Self.choose(app, SessionChoose(action, to: chat))
                if !ok, missed == nil { missed = chat.id }
            }
            if let missed {
                NSApp.activate()
                app.workbench.focus(session: missed)
            }
        }
        onEnd(.answered)
    }

    /// Sends an answer the user picked in the question's menu. If the question is gone (answered in the terminal, or
    /// another question is on screen), Kelp shows the agent instead.
    /// `command` if the card shows all of it (`code`). A longer one is allowed in the chat.
    static func whole(_ command: String) -> String? {
        let rows = command.split(separator: "\n", omittingEmptySubsequences: false).map { $0.count / 40 + 1 }
        return rows.reduce(0, +) <= codeRows ? command : nil
    }
    static let codeRows = 8

    func pick(_ label: String) {
        guard !isNew else { return }
        let id = session, app = app, command = app.session(id)?.asksWhole
        let choice = SessionChoose(
            id: id, answer: label, question: question, questionId: members.first?.questionId,
            whole: command.flatMap(Self.whole))
        Task {
            if await !Self.choose(app, choice) {
                NSApp.activate()
                app.workbench.focus(session: id)
            }
        }
        onEnd(.answered)
    }

    /// Sends the typed reply with Kelp left behind, as a banner does. If the agent refuses it (say, a half-typed line
    /// sits in its prompt), Kelp shows the agent instead.
    @objc func send() {
        say(reply.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func say(_ text: String) {
        guard !text.isEmpty, !sending else { return }
        guard heads == nil else { return sayHere(text) }
        let id = session, app = app
        Task {
            if await app.call(SessionSend(id: id, text: text, enter: true)) == nil {
                NSApp.activate()
                app.workbench.focus(session: id)
            }
        }
        onEnd(.answered)
    }

    /// Sends words from a card behind an edge, which stays until the agent has them. If they can't be sent, they stay
    /// in the card with the reason under them, and Kelp stays behind.
    private func sayHere(_ text: String) {
        sending = true
        Task {
            let error = await Self.deliver(app, SessionSend(id: session, text: text, enter: true))
            sending = false
            guard let error else { return onEnd(.answered) }
            let place = app.worktree(shown.worktreeId).flatMap { app.groupName($0) ?? app.projectName($0.repoId) } ?? ""
            let why =
                (error as? RPCError)?.isHalfTyped == true
                ? String(localized: "Not sent: \(place) has a line you typed and haven’t sent.")
                : String(localized: "Not sent: \(AppModel.message(error))")
            // The card went back meanwhile: the strip keeps the words, and Kelp says why when it is next looked at.
            guard !closed else { return Banner.show(why, style: .error) }
            tell(why)
        }
    }

    private func tell(_ why: String) {
        if let unsent {
            unsent.stringValue = why
        } else if let stack = reply.superview as? NSStackView, let at = stack.arrangedSubviews.firstIndex(of: reply) {
            let label = NSTextField(wrappingLabelWithString: why)
            label.font = .ui(TextSize.row)
            label.textColor = .textRed
            label.preferredMaxLayoutWidth = width - 2 * inset
            stack.insertArrangedSubview(label, at: at + 1)
            label.widthAnchor.constraint(equalToConstant: width - 2 * inset).isActive = true
            unsent = label
            NotificationCenter.default.addObserver(
                self, selector: #selector(edited), name: NSControl.textDidChangeNotification, object: reply)
        }
        // ⏎ selects the whole reply, and the next key would replace it.
        reply.currentEditor()?.selectedRange = NSRange(location: (reply.stringValue as NSString).length, length: 0)
        onResize?()
        guard let window = reply.window else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: why, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// The reply is being changed, so what was wrong with the last one goes.
    @objc private func edited() {
        guard let unsent else { return }
        NotificationCenter.default.removeObserver(
            self, name: NSControl.textDidChangeNotification, object: reply)
        unsent.removeFromSuperview()
        self.unsent = nil
        onResize?()
    }

    /// Shows the card above the strip, or below it when the strip is at the top of a screen, lined up with the strip's
    /// corner.
    func show(by strip: NSRect, in area: NSRect?, at corner: StripCorner) {
        guard let shown = panel, let content = shown.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = content.fittingSize
        let left = corner.isLeft ? strip.minX : corner.isRight ? strip.maxX - size.width : strip.midX - size.width / 2
        hangs = corner.isTop
        let bottom = corner.isTop ? strip.minY - Metrics.gapWide - size.height : strip.maxY + Metrics.gapWide
        var frame = NSRect(x: left, y: bottom, width: size.width, height: size.height)
        if let area {
            frame.origin.x = min(max(frame.minX, area.minX + Metrics.gapWide), area.maxX - size.width - Metrics.gapWide)
        }
        shown.slideIn(to: frame, by: CGVector(dx: 0, dy: Motion.reduced ? 0 : -8))
        // The card takes the keys now. Kelp stays behind, so the app in front is still in front once the card closes.
        shown.makeKey()
        if reply.superview != nil { shown.makeFirstResponder(reply) }
        watch()
    }

    /// Shows the card beside a chat's row or name in Kelp's `window`, which takes it along. The keys stay where they
    /// are.
    func show(beside side: NSRect, over window: NSWindow?) {
        hangs = true
        panel?.stand(beside: side, over: window)
        Banner.speak([app.catalog.displayName(shown), question].joined(separator: ": "), urgent: true)
    }
    /// Goes where the chat went.
    func follow(_ side: NSRect, in window: NSWindow?) {
        guard let panel, let window else { return }
        let to = StripPanel.frame(panel.frame.size, beside: side, in: window.frame)
        if !panel.isGoing(to: to) { panel.go(to: to) }
    }

    /// A click in another app, or on another Space, closes the card, as it would close a popover. Clicks on the strip
    /// itself go to Kelp and aren't handled here.
    private func watch() {
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnd(.left) }   // AppKit hands a monitor its events on the main thread
        }
        watchers = [outside].compactMap { $0 }
        spaces = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnd(.left) }   // queue: .main
        }
    }

    func close() {
        closed = true
        arm?.cancel()
        watchers.forEach(NSEvent.removeMonitor)
        watchers = []
        if let spaces { NSWorkspace.shared.notificationCenter.removeObserver(spaces) }
        spaces = nil
        // The card fades out as the strip does, rather than vanishing at once.
        panel?.fadeOut()
        panel = nil
    }
}
