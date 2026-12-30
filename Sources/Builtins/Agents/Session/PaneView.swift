import AppKit
import Core
import DesignKit
import KelpKit
import TerminalKit
import WorkbenchKit

/// One terminal bound to one daemon session, rendered by libghostty. The terminal runs `kelp attach`, so the daemon
/// keeps the process.
@MainActor
final class PaneView: NSView {
    let sessionId: String
    let app: AppModel
    /// The terminal view. It is nil after the pane lets go of its attach (`letGo`), until the pane is shown again.
    var ghostty: GhosttyTerminalView?
    let endedLabel = NSTextField(labelWithString: String(localized: "Session ended"))
    let restartButton = NSButton()
    /// The bar that says the session stopped and offers what to do about it. It sits under the output, so it covers
    /// none of it, and it has no height while the session runs.
    private lazy var endedBar = Bar.foot([endedLabel], [runAgainButton, restartButton, closeButton])
    private lazy var runAgainButton = NSButton.primary(
        NSButton(title: String(localized: "Run Again"), target: self, action: #selector(runAgainTapped)))
    private lazy var closeButton = NSButton(
        title: String(localized: "Close"), target: self, action: #selector(closeTapped))
    let endedSlot = NSView()
    private(set) lazy var endedHeight = endedSlot.heightAnchor.constraint(equalToConstant: 0)
    private var endedLeaving = false
    /// What of the user's the chat was let into, over the terminal (`PaneView+Lines.swift`).
    let lines = ChatLines()
    /// The bar under the terminal that lists the commands an agent ran.
    private let commands: CommandsBar
    /// The strip over the bottom of the terminal, made the first time a plan limit stops this agent.
    private var limitStrip: NSView?
    /// The card that also sits there, made the first time this agent asks to change a database (`DatabaseAskCard`).
    var askCard: DatabaseAskCard?
    /// What Overview asks for, over its terminal (`OverviewAskCard`).
    private(set) var overviewCard: NSView?
    /// The chat as Kelp draws it, over the terminal while the user looks at it so (`PaneView+Chat.swift`).
    var chat: ChatSurface?
    /// Another pane is the one you're in (`SwitchingTab.isOther`).
    var isOther = false { didSet { chat?.model.isOther = isOther } }
    /// What floats in the corner of the terminal (`PaneView+Corner.swift`), and the room it has.
    var corner: NSView?
    let cornerRoom = TerminalCorner.Room()
    var lock: LockPill?   // made the first time the program waits for a password (`followPassword`)
    /// Whether `kelp attach` still streams, and which daemon it streams from (the value of `AppModel.connections` when
    /// it started).
    private(set) var attached = true
    private var attachedTo: Int
    /// When the terminal attached. A session that lost its host after that ended this attach, though it streams on.
    private(set) var attachedAt = Date()
    /// The status and the program seen last. When a session goes from running to paused, or its program is started
    /// again under its id, the daemon ends `kelp attach` for all of its terminals, this one included.
    private var lastStatus: AgentStatus?, lastPid: Int32?
    /// True when the pane is the console in the commands bar under an agent's terminal. That bar says itself how the
    /// command ended, so the pane shows no ended bar and offers no splits.
    let embedded: Bool
    /// Its tries to attach again by itself after a wake (`PaneView+Heal.swift`).
    var heal = Heal()

    var onClose: ((PaneView) -> Void)?
    var onRestart: ((PaneView) -> Void)?
    /// Called when the pane goes to the chat view (true) or back to the terminal.
    var onChatShown: ((Bool) -> Void)?

    init(session: Session, app: AppModel, embedded: Bool = false) {
        sessionId = session.id
        self.app = app
        self.embedded = embedded
        // Cut short by Kelp's going down: it shows what it printed last, not woken, and attaches once it goes on.
        attachedTo = session.interrupted ? -1 : app.connections
        commands = CommandsBar(session: session.id, app: app)
        super.init(frame: .zero)
        wantsLayer = true
        commands.translatesAutoresizingMaskIntoConstraints = false
        addSubview(commands)
        NSLayoutConstraint.activate([
            commands.leadingAnchor.constraint(equalTo: leadingAnchor),
            commands.trailingAnchor.constraint(equalTo: trailingAnchor),
            commands.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        buildEndedBar()
        buildLines()
        attached = !(session.interrupted || asksFirst(session))
        buildTerminal(session, attached ? nil : Self.replay(session))   // what it printed last, until it goes on
        if !embedded { followCorner() }
        commands.onClosed = { [weak self] in self?.focus() }
        followPassword()
        registerForDraggedTypes([.fileURL, .png, .tiff, .string, .chatGift])
        followGift()
        followPasteMenu()
        update(session)
        track(owner: self) { [app] in
            app.connections
        } changed: { [weak self] _ in
            self?.settle()
        }
        if session.role == .overview {
            let card = OverviewAskCard.over(app, session.id)
            overviewCard = card
            overlay(card)
        }
        if !embedded, ChatViews(app: app).isChat(session) { showChat(true) }
        followHeal(session)
        if let wid = session.worktreeId {   // an agent started by typing in a terminal asks there too
            let sid = session.id
            track(owner: self) { [app] in
                let row = app.session(sid)
                return row?.asksPermission == true || app.part { LoginAsks() }.current(row) != nil
            } changed: { [weak self] asks in
                if asks { self?.showAskCard(worktree: wid) }
            }
        }
    }

    /// Places a card over the bottom of the terminal, inset from its edges, above the ended bar.
    func overlay(_ card: NSView) {
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.gapWide * 1.5),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.gapWide * 1.5),
            card.bottomAnchor.constraint(equalTo: endedSlot.topAnchor, constant: -Metrics.gapWide * 1.5)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    private lazy var preview = PathPreview(app: app)
    private lazy var linkPill = LinkPill(in: self, above: endedSlot)

    private static func terminal(_ session: Session) -> GhosttyTerminalView {
        let kelp = Bundle.main.bundleURL.appendingPathComponent(
            Bundle.main.bundleIdentifier == nil ? "kelp" : "Contents/MacOS/kelp"
        ).path
        return GhosttyTerminalView(
            command: ShellQuote.word(kelp) + " attach \(session.id)", cwd: session.cwd,
            env: ["KELP_SOCKET": Paths.socket.path, "KELP_HOME": Paths.root.path, "KELP_PANE": "1"])
    }

    private func buildTerminal(_ session: Session, _ shown: GhosttyTerminalView? = nil) {
        let id = session.id, terminal = shown ?? Self.terminal(session)
        ghostty = terminal
        terminal.hidesTyping = app.session(id)?.passwordPrompt == true
        terminal.isHidden = chat != nil
        terminal.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminal, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            terminal.topAnchor.constraint(equalTo: lines.bottomAnchor),
            terminal.leadingAnchor.constraint(equalTo: leadingAnchor),
            terminal.trailingAnchor.constraint(equalTo: trailingAnchor),
            terminal.bottomAnchor.constraint(equalTo: endedSlot.topAnchor)
        ])
        terminal.onExit = { [weak self] in
            self?.attached = false
            self?.settle()
        }
        terminal.onSearch = { [weak self] in self?.searchEvent($0) }
        terminal.onCopy = { [weak terminal] in terminal?.flash($0) }
        // Paths the agent prints are relative to its folder, which is its own worktree once it has moved into one.
        let cwd = { [app] in app.session(id)?.currentDir ?? session.cwd }, wid = session.worktreeId
        let projects = { [app] in app.repos.map(\.path) }, app = app
        // Once Ghostty's call returned: it holds its surface's lock, which the terminal waits for to give up the focus.
        terminal.onOpenURL = { url in
            Task { Self.openLink(url, cwd: cwd(), elsewhere: projects(), workspace: wid, session: id, in: app) }
        }
        terminal.onPasteRefused = {
            Banner.show(
                String(
                    localized:
                        "Not pasted: a program put these lines on the clipboard, and this terminal would run them as typed. Copy them yourself to paste here."
                ))
        }
        terminal.onOpenPath = { [weak self] in self?.openPath($0, $1) ?? false }
        terminal.onPathAt = { [app] tokens in
            if let chat = tokens.compactMap(AgentActions(app).chat(linked:)).first { return chat.displayTitle }
            let dir = cwd(), roots = projects(), project = app.worktree(app.workbench.workspaceId)?.path
            // The lookup stats files in every project: off the main thread, so a slow volume doesn't stall the window.
            return await Task.detached {
                TerminalPaths.shown(tokens, cwd: dir, elsewhere: roots, project: project)
            }.value
        }
        terminal.onLinkHover = { [weak self] in self?.linkPill.show($0) }
        terminal.onHoverWord = { [weak self, weak terminal] tokens, rect in
            guard let self, let terminal else { return }
            self.preview.show(tokens, rect: rect, in: terminal, cwd: cwd(), worktree: wid)
        }
    }

    private func buildEndedBar() {
        endedLabel.font = .ui(TextSize.row)   // 500 is for what is selected
        restartButton.title = String(localized: "Restart")
        restartButton.target = self
        restartButton.action = #selector(restartTapped)
        // A long command line leaves the buttons their room and the pane beside this one its width.
        endedLabel.lineBreakMode = .byTruncatingTail
        endedLabel.allowsExpansionToolTips = true
        endedLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        endedBar.stack.setClippingResistancePriority(.init(2), for: .horizontal)
        for button in [runAgainButton, restartButton, closeButton] {
            button.bezelStyle = .push
            button.controlSize = .small
        }
        endedSlot.clipsToBounds = true
        for v in [endedSlot, endedBar] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(endedSlot)
        endedSlot.addSubview(endedBar)
        NSLayoutConstraint.activate([
            endedHeight, endedSlot.bottomAnchor.constraint(equalTo: commands.topAnchor),
            endedSlot.leadingAnchor.constraint(equalTo: leadingAnchor),
            endedSlot.trailingAnchor.constraint(equalTo: trailingAnchor),
            endedBar.topAnchor.constraint(equalTo: endedSlot.topAnchor),
            endedBar.leadingAnchor.constraint(equalTo: endedSlot.leadingAnchor),
            endedBar.trailingAnchor.constraint(equalTo: endedSlot.trailingAnchor)
        ])
    }

    /// Brings the pane in line with its session and connection. A new connection may mean a new daemon (after an
    /// update, Restart Background Service or a crash), and this stream no longer reaches the session there. libghostty
    /// reports that `kelp attach` exited only after a key press, so the new connection is the sign to act on. A pause
    /// is a sign too, because the daemon hangs up the terminals of a session it pauses (when its workspace is archived
    /// or closed). If the session lives on, the pane attaches again, but only on screen. A hidden tab attaches when it
    /// is shown, so a restart doesn't wake every paused agent. A paused session attaches again when it is next shown
    /// (which wakes it, as opening any paused tab does) or on Resume, and never on screen right after its pause.
    /// Against the same daemon, attaching again is one history replay and loses nothing. When the session has ended,
    /// the pane says "Session ended".
    func settle(shown: Bool = false) {
        let session = app.session(sessionId), model = app
        if session?.status == .paused, let was = lastStatus, was != .paused { attached = false }
        // A program that ended keeps its terminals attached (they show its last screen), so `kelp attach` doesn't end
        // when the host drops, and libghostty hears nothing: the record says when, and a drop after this terminal
        // attached ended what it shows. It attaches again as after a pause: when shown, on Reconnect or by itself.
        if let session, session.connectionLost, session.statusAt ?? .distantPast > attachedAt { attached = false }
        // Started again under its id, with a choice of the chat's or from an earlier turn: this terminal follows it, a
        // hidden one once it's shown. One that was paused, or whose host was gone, came back for this terminal.
        let anew = session != nil && session?.pid != lastPid && ![nil, .paused, .exited].contains(lastStatus)
        (lastStatus, lastPid) = (session?.status, session?.pid)
        if anew, window == nil { return letGo() }
        if anew { attached = false }
        let cutShort = session?.interrupted == true   // it waits for Continue: the stream from a daemon gone is over
        if cutShort, model.connections != attachedTo { attached = false }
        // A session whose connection to its host dropped (after a sleep or a network change) attaches again when it
        // is shown, as a paused one does: to its agent, which still runs in tmux on the host under the same session.
        if let session, !cutShort, session.status != .exited || session.connectionLost && shown && !asksFirst(session),
            model.connected, window != nil,
            model.connections != attachedTo || (shown || anew) && !attached
        {
            reattach(session)
        }
        // A pane let go of while hidden, whose session ended meanwhile, shows its last screen again: the session's log
        // printed back above the ended bar, as if it had stayed.
        if released, let session, session.status == .exited, window != nil {
            released = false
            buildTerminal(session, Self.replay(session))
        }
        healIfDue(session, shown: shown)
        let paused = !attached && session?.status == .paused
        // A pane let go of while hidden has not stopped. Otherwise the ended bar would greet the tab when it is shown
        // again, and then fade.
        let stopped = !embedded && (!attached && !released || session?.status == .exited)
        if stopped, endedLeaving {   // stopped again while the bar was fading out
            endedLeaving = false
            endedBar.animator().alphaValue = 1
        }
        if stopped != (endedHeight.constant > 0), !endedLeaving {
            if stopped {
                endedHeight.constant = endedBar.fittingSize.height
                endedBar.comeIn()
            } else if window == nil || Motion.reduced {
                endedHeight.constant = 0
            } else {
                // The bar fades out the way it came in, and the terminal takes its room only once it's gone, so the
                // bar isn't cut off in a single frame.
                endedLeaving = true
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = Motion.leave
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    endedBar.animator().alphaValue = 0
                } completionHandler: { [weak self] in
                    MainActor.assumeIsolated {   // AppKit runs it on the main thread
                        guard let self, self.endedLeaving else { return }
                        self.endedLeaving = false
                        self.endedHeight.constant = 0
                        self.endedBar.alphaValue = 1
                    }
                }
            }
        }
        // When the connection is lost (Session.connectionLost), the agent still runs in tmux on the host, and
        // Reconnect attaches to it again.
        let lost = session?.connectionLost == true, again = paused || lost ? nil : session.flatMap(Self.endedWords)
        endedLabel.stringValue =
            paused
            ? Self.pausedWords(session)
            : lost ? lostWords(session) : again ?? Self.endingWords(exitCode: session?.exitCode)
        runAgainButton.isHidden = again == nil
        restartButton.isHidden = again != nil || healing   // it reconnects by itself
        restartButton.title =
            paused ? Self.pausedButton(session) : lost ? String(localized: "Reconnect") : String(localized: "Restart")
    }

    func reattach(_ session: Session) {
        let focused = ghostty.map { window?.firstResponder === $0 } ?? false
        findBar?.removeFromSuperview()
        findBar = nil   // the find bar searched the old terminal
        ghostty?.removeFromSuperview()
        attached = true
        released = false
        attachedTo = app.connections
        attachedAt = Date()
        buildTerminal(session)
        if focused { focus() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        settle(shown: true)
        offScreen?.cancel()
        offScreen = nil
        guard window == nil else { return }
        let wait = Self.offScreenWait(hibernateMinutes: app.settings[SettingKeys.hibernateMinutes])
        offScreen = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.letGo() }
        }
    }

    private(set) var offScreen: Task<Void, Never>?

    /// How long a terminal out of sight keeps its surface. Each surface takes about 50 MB of GPU memory, so a few
    /// hidden tabs add up.
    static let releaseAfter: TimeInterval = 5 * 60
    /// Returns how long a hidden terminal waits before it lets go: `releaseAfter`, or less when idle agents pause
    /// sooner. It must not wait longer, because the daemon pauses only an agent that nobody is attached to.
    static func offScreenWait(hibernateMinutes: Double) -> TimeInterval {
        hibernateMinutes > 0 ? min(releaseAfter, hibernateMinutes * 60) : releaseAfter
    }

    /// True after the pane let go of its terminal while out of sight (`letGo`). The session hasn't stopped, it is only
    /// not drawn, and the pane attaches anew when it is shown again.
    private(set) var released = false

    /// Called once the pane has been out of sight for a while (`offScreenWait`). It removes the terminal, and `kelp
    /// attach` with it, while the session runs on in the daemon. Letting go pauses nothing, but with nobody attached,
    /// the daemon's Pause idle agents setting may pause an idle agent. A tab in any window (a group's own window too,
    /// minimised or not) is never let go of. When the pane is shown again, it attaches anew (`settle`), which is one
    /// history replay, or a wake if its agent was paused meanwhile.
    func letGo() {
        guard window == nil, attached else { return }
        findBar?.removeFromSuperview()
        findBar = nil
        ghostty?.removeFromSuperview()
        ghostty = nil
        attached = false
        released = true
    }

    func update(_ session: Session) {
        settle()
        guard limitStrip == nil, session.limitHit != nil else { return }
        let strip = LimitStrip(app: app, session: session.id)   // it shows and hides itself
        limitStrip = strip
        overlay(strip)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.height != frame.height
        super.setFrameSize(newSize)
        roomChanged()
        if changed { commands.paneResized() }
    }

    /// The terminal's columns × rows right now. Each read also stores the grid in `app.workbench.terminalGrid`, because
    /// the last grid seen anywhere sizes the next terminal before it is on screen.
    var gridSize: (cols: Int, rows: Int)? {
        if let grid = ghostty?.gridSize {
            app.workbench.terminalGrid = grid
            return grid
        }
        return nil
    }

    @objc private func closeTapped() { onClose?(self) }
    /// On a paused pane the button is Resume, and on a pane whose host dropped it is Reconnect. Both attach again,
    /// which wakes the agent. Otherwise the button is Restart, and the session starts over.
    @objc private func restartTapped() {
        if !attached, Self.continueCutShort(app.session(sessionId), app) { return }   // attached once it goes on
        if !attached, let session = app.session(sessionId), session.status == .paused || session.connectionLost {
            reconnect(session)
            settle()
        } else {
            onRestart?(self)
        }
    }

    var findBar: FindCard?

    /// Where a dragged file will land, as on an editor pane; made at the first drag (`PaneView+Drops.swift`).
    lazy var dropHint = DropHint()
}
