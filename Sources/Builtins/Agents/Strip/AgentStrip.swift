import AppKit
import Core
import DesignKit
import KelpKit

/// A strip of workspaces shown over the Dock while Kelp is behind another app. It shows each workspace's agents at a
/// glance and opens the workspace whose agent asks into a pill, and a click answers from a card without bringing Kelp
/// forward. It starts at the bottom of the visible screen, one level below the Dock, so a Dock that always shows keeps
/// its own room and an auto-hiding Dock slides over the strip and away. When dragged, the strip goes to the nearest
/// corner.
@MainActor
final class AgentStrip {
    struct State: Equatable { var items: [StripItem], mode: String?, comesFor: String?, fullScreen: Bool }
    /// How long the strip waits after Kelp goes behind another app, so a quick trip there and back doesn't flash it.
    private static let settle: TimeInterval = 0.6

    let app: AppModel
    var state = State(items: [], mode: nil, comesFor: nil, fullScreen: true)
    /// The sessions the user put off with Later. Each stays off the strip until its agent's state changes.
    private var putOff: Set<String> = []
    /// When the strip, hidden for a while (say, for a call or a talk), comes back. This isn't saved, so a restart
    /// brings the strip back.
    private(set) var hiddenUntil: Date?
    private var hideEnds: Timer?
    private var settling: Timer?
    /// Set when the user just answered a question, so the next question opens in a card right away.
    private var goesOn = false
    var place = StripPlace.load()
    /// Where the strip stood before a call moved it behind the screen edge (`call(_:)`), or nil outside a call. An
    /// inner nil means the strip stood above the Dock.
    var beforeCall: StripPlace??
    let calls = CallWatch()
    /// Set when the user moves the strip by hand during the current call, so it stays where they put it.
    var placedInCall = false
    var corner: StripCorner { place?.corner ?? .bottom }
    var tip: StripTip?
    /// Fires when finished work that the user already read in Kelp is due to leave the strip.
    private var expiry: Timer?
    private var tipTimer: Timer?
    /// The strip while it stands behind a screen edge (`AgentStrip+Side`).
    let side = StripSide()
    /// Taps the trackpad as a card opens out of the edge.
    var haptics: NSHapticFeedbackPerformer = NSHapticFeedbackManager.defaultPerformer
    /// The news already told, by a line out of the edge or by a flash of a tile, so each piece is told once.
    private var told: Set<String> = []
    var panel: StripPanel?
    /// Counts each move the strip is sent on, so the spring back at the end of a move can tell whether a newer move
    /// has started since.
    var moves = 0
    /// Set when the strip moved to a new place, so the next `put` swings a little past it and settles back, as a thrown
    /// thing does.
    var springs = false
    let row = StripRow()
    lazy var rowGround = FloatingCard.ground(row, radius: StripButton.stripHeight / 2)
    private var buttons: [String: StripButton] = [:]
    var card: StripCard?
    /// The chats the user took one by one, with the question they asked then (`SameQuestion`).
    private var apart: [String: String] = [:]
    private var observers: [NSObjectProtocol] = []
    var screens: [NSRect] = []   // as they last were (`screensChanged`)
    /// The workspace opened into a pill at the last layout, nil behind an edge. While the pointer is on the strip, the
    /// layout stays as it was (`frozen`).
    private(set) var laidOut: String?
    /// Set when something changed while the strip stood still under the pointer, so it is laid out again once the
    /// pointer leaves.
    private(set) var deferred = false
    private var relayout: Timer?
    /// The row's last measured width and the key it was measured for (`width(of:)`). `measures` counts how many times
    /// the row was measured, for tests.
    var measured: (key: Measured, width: CGFloat)?
    var measures = 0
    /// What the strip showed and where, at its last layout. A refresh that finds the same look lays out nothing.
    private var lastLook: Look?
    private struct Look: Equatable {
        let state: State, place: StripPlace?, pointerOn: Bool, screens: [NSRect]
    }

    init(app: AppModel) { self.app = app }

    /// Returns the app's single strip.
    static func of(_ app: AppModel) -> AgentStrip { app.part { AgentStrip(app: app) } }

    func start() {
        track(owner: self) { [app, weak self] in
            Self.state(app, putOff: [], behind: self?.place?.edge != nil)
        } changed: { [weak self] _ in
            self?.refresh()
        }
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (AgentStrip) -> Void) -> NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { _ = self.map(act) }   // queue: .main
            }
        }
        observers = [
            on(NSApplication.didBecomeActiveNotification) { $0.refresh() },
            on(NSApplication.didResignActiveNotification) { $0.settleThenRefresh() },
            on(NSApplication.didChangeScreenParametersNotification) { $0.screensChanged() }
        ]
        calls.onChange = { [weak self] on in self?.call(on) }
        calls.start()
    }

    private func settleThenRefresh() {
        settling?.invalidate()
        settling = Timer.scheduledTimer(withTimeInterval: Self.settle, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }   // the main run loop's timer
        }
    }

    /// Builds the strip's state. Sessions on a muted row stay off the strip, as they stay off banners, and so do the
    /// sessions put off with Later. Behind an edge (`behind`), so does finished work once it was looked at.
    static func state(_ app: AppModel, putOff: Set<String>, behind: Bool = false) -> State {
        let now = Date()
        let loud = app.sessions.filter {
            StripModel.cell($0, now: now, keepsRead: !behind) != nil && !Mutes.isMuted($0, in: app)
                && !putOff.contains(StripModel.key($0))
        }
        // Only the workspaces with news, as naming one goes through them all. Not the groups of Kelp's own chores, as
        // they are in no list: what they ask comes through Needs You.
        let busy = Set(loud.map(\.worktreeId))
        let shown = app.openWorkspaces.filter { busy.contains($0.id) }.map { worktree in
            (
                id: worktree.id,
                name: app.groupName(worktree) ?? app.projectName(worktree.repoId) ?? worktree.displayName,
                repo: app.repo(worktree.repoId)?.path
            )
        }
        return State(
            items: StripModel.items(
                loud, workspaces: shown + StripModel.bots(app), now: now, keepsRead: !behind, asks: app.asks
            )
            .map { StripModel.ci($0, app) },
            mode: app.settings[SettingKeys.dockStrip],
            comesFor: app.settings[SettingKeys.dockStripComesFor],
            fullScreen: app.settings[SettingKeys.dockStripFullScreen])
    }

    var isShowing: Bool { panel?.isVisible == true }
    var frame: NSRect? { panel?.frame }
    /// Whether Kelp is the front app, in which case the strip steps aside. Tests replace it, because another test
    /// running at the same time may bring the test process to the front.
    var front: () -> Bool = { NSApp.isActive }
    /// Where the pointer is on the screen. Tests put it where they need it.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    /// Whether the strip moves and fades, or jumps straight to where it ends. Tests turn it off, because a main thread
    /// busy with other tests never runs an animation to its end.
    var animates = true
    var panelForTests: NSPanel? { panel }
    var isOff: Bool { app.settings[SettingKeys.dockStrip] == "off" }

    /// Hides the strip until the given date, whatever news comes meanwhile. Nil brings the strip back now.
    func hide(until: Date?) {
        hiddenUntil = until
        hideEnds?.invalidate()
        hideEnds = until.map { end in
            Timer.scheduledTimer(withTimeInterval: end.timeIntervalSinceNow, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {   // the main run loop's timer
                    self?.hiddenUntil = nil
                    self?.refresh()
                }
            }
        }
        refresh()
    }

    /// Keeps this session's agent off the strip until its state changes.
    func later(_ session: String) {
        if let found = app.session(session) { putOff.insert(StripModel.key(found)) }
        closeCard()
        refresh()
    }

    func refresh() {
        if !putOff.isEmpty { putOff.formIntersection(app.sessions.map(StripModel.key)) }
        guard hiddenUntil == nil, !isOff, !front() else { return goAway() }   // whatever the agents do
        state = Self.state(app, putOff: putOff, behind: place?.edge != nil)
        guard wanted else {
            goAway()
            return
        }
        if let edge = place?.edge {
            panel?.apply(fullScreen: state.fullScreen)
            (laidOut, lastLook) = (nil, nil)
            return refreshSide(at: edge, appeared: !isShowing)
        }
        // The strip is up and would show the same things in the same place, on screens of the same size, so this
        // refresh has nothing to change.
        let look = Look(
            state: state, place: place, pointerOn: row.pointerOn,
            screens: NSScreen.screens.map(\.visibleFrame))
        if look == lastLook, isShowing, card == nil, !goesOn, !deferred, !calls.inCall { return }
        panel?.apply(fullScreen: state.fullScreen)
        let wasUp = isShowing
        // While the pointer is on the strip, the tiles stay where they are, because a pill moving to other news would
        // slide away the tile the user is aiming at. Meanwhile news shows as a mark on its tile, and the strip is laid
        // out again once the pointer leaves.
        let frozen = row.pointerOn && wasUp && laidOut != nil
        var opened = StripModel.opened(state.items)
        if frozen, let was = laidOut, state.items.contains(where: { $0.workspace == was }) {
            opened = was
        }
        deferred =
            frozen
            && (opened != StripModel.opened(state.items) || Set(buttons.keys) != Set(state.items.map(\.workspace)))
        let shownNow = state.items.compactMap { item -> StripButton? in
            guard let button = buttons[item.workspace] ?? (frozen ? nil : StripButton()) else { return nil }
            buttons[item.workspace] = button
            button.update(item, open: item.workspace == opened, app: app)
            button.onClick = { [weak self] in self?.clicked(item) }
            button.onMenu = { [weak self] in self?.menu(for: item) ?? NSMenu() }
            button.onHover = { [weak self, weak button] on in
                if let button { self?.hover(item, on: on, over: button, open: item.workspace == opened) }
            }
            return button
        }
        if !frozen {
            row.setViews(shownNow, in: .leading)
            buttons = buttons.filter { key, _ in state.items.contains { $0.workspace == key } }
            laidOut = opened
        }
        if let card, !state.items.contains(where: { $0.session == card.session && $0.cell != .working }) {
            closeCard()
        }
        // A new question came while a card was up. The card shows what Allow answers, so the new question gets a card
        // of its own.
        else if let card, card.question != app.session(card.session)?.summary {
            closeCard()
            goesOn = true
        } else if let card {
            card.regroup(group(of: card.session))
        }
        if !frozen { put(appearing: !wasUp) }
        lastLook = frozen ? nil : look
        follow(opened)
        expireDone()
        // Nothing flashes when the strip has just come up, because that is news enough.
        let news = takeNews(upTo: StripModel.loudest(state.comesFor))
        if wasUp { for item in news { buttons[item.workspace]?.flash(item.cell) } }
        // When the strip first comes up during a call, it goes behind the edge, as it would have when the call began.
        if calls.inCall, !placedInCall, beforeCall == nil, place?.edge == nil, isShowing { call(true) }
    }

    /// Returns each piece of news once, if it is as loud as `upTo`.
    func takeNews(upTo: DockFace.Cell) -> [StripItem] {
        let news = StripModel.news(state.items, told: told, upTo: upTo)
        told = Set(state.items.filter { $0.cell != .working }.map(StripModel.newsKey))
        return news
    }

    /// Called when the pointer enters or leaves the strip. What was put off under it is laid out once it leaves.
    func hoverStrip(_ on: Bool) {
        row.pointerOn = on
        relayout?.invalidate()
        if !on, deferred {
            relayout = Timer.scheduledTimer(withTimeInterval: Motion.hoverOpen, repeats: false) { [weak self] _ in
                // the main run loop's timer
                MainActor.assumeIsolated { if self?.row.pointerOn == false { self?.refresh() } }
            }
        }
    }

    /// Sets a timer for when the next finished, already-read agent is due to leave the strip. Nothing else changes at
    /// that moment, so nothing else would refresh the strip.
    private func expireDone() {
        expiry?.invalidate()
        let ends = app.sessions.filter { DockIcon.cell($0) == nil && StripModel.cell($0, now: Date()) == .done }
            .compactMap { $0.statusAt?.addingTimeInterval(StripModel.recent) }
        guard let next = ends.min() else { return }
        expiry = Timer.scheduledTimer(withTimeInterval: max(1, next.timeIntervalSinceNow), repeats: false) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }   // the main run loop's timer
        }
    }

    /// After an answer, opens the next question's card at once, so answering several in a row takes one click each, not
    /// two.
    private func follow(_ opened: String?) {
        guard goesOn, card == nil else { return }
        goesOn = false
        if let item = state.items.first(where: { $0.workspace == opened }), item.cell == .asks { open(item) }
    }

    /// Shows a tip over the strip that says what the tile under the pointer stands for. The tip floats above, so the
    /// strip doesn't change size and the tile stays under the pointer. The tip comes after a moment's rest, like a
    /// hover card, and at once when the pointer moves on to the next tile.
    private func hover(_ item: StripItem, on: Bool, over button: NSView, open: Bool) {
        tipTimer?.invalidate()
        // The open pill already says what its agent is doing. It gets a tip only for what its words leave out, such as
        // the other agents, the CI mark, or what a working agent does.
        guard on, !open || item.agents.count > 1 || item.cell == .working || item.ci != nil else {
            tipTimer = Timer.scheduledTimer(withTimeInterval: Motion.hoverClose, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.tip?.hide() }   // the main run loop's timer
            }
            return
        }
        let wait = tip?.isShowing == true ? Motion.hoverOpenWarm : Motion.hoverOpen
        tipTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self, weak button] _ in
            MainActor.assumeIsolated {   // the main run loop's timer
                guard let self, let button, let window = button.window else { return }
                let tip = self.tip ?? StripTip()
                self.tip = tip
                tip.show(
                    item, over: window.convertToScreen(button.convert(button.bounds, to: nil)), below: self.corner.isTop
                )
            }
        }
    }

    /// A click on a question, a failure or finished work opens its card, to answer from the strip. A click on work
    /// going on shows its workspace in Kelp.
    private func clicked(_ item: StripItem) {
        tip?.hide()
        if item.cell == .working {
            NSApp.activate()
            StripModel.show(item, app)
            return
        }
        if card?.session == item.session {
            closeCard()
            return
        }
        open(item)
    }

    /// Opens the item's card over the strip.
    private func open(_ item: StripItem) {
        closeCard()
        guard let session = app.session(item.session), let panel else { return }
        let asking = places(state.items.filter { $0.cell == .asks }.compactMap { app.session($0.session) })
        let index = SameQuestion.place(of: item.session, in: asking)
        let position = index.flatMap { asking.count > 1 ? ($0 + 1, asking.count) : nil }
        let newCard = StripCard(
            session, app: app, fullScreen: state.fullScreen, position: position, group: group(of: item.session)
        ) { [weak self] end in
            switch end {
            case .later: self?.later(item.session)
            case .apart: self?.takeApart(item)
            case .answered:
                self?.goesOn = true
                self?.closeCard()
            case .left: self?.closeCard()
            }
        }
        let by = panel.frame
        newCard.show(by: by, in: NSScreen.screens.first { $0.frame.intersects(by) }?.visibleFrame, at: corner)
        card = newCard
    }

    /// The chats that ask, as a card counts them: a group asking the same permission is one place.
    func places(_ sessions: [Session]) -> [[Session]] {
        let asking = sessions.filter { $0.status == .waiting && StripCardKind.of($0) != .look }
        return SameQuestion.places(asking, project: { [app] in app.worktree($0.worktreeId)?.repoId }, apart: apart)
    }

    /// The chats in projects not archived that ask the same as `id`, `id` among them.
    func group(of id: String) -> [Session] {
        let all = places(
            app.sessions.filter { $0.isBotChat || app.worktree($0.worktreeId).map { !$0.archived } == true })
        return SameQuestion.place(of: id, in: all).map { all[$0] } ?? []
    }

    /// One by One: the group's chats get cards of their own, starting with the one clicked.
    func takeApart(_ item: StripItem) {
        for s in card?.members ?? [] { apart[s.id] = s.summary }
        if place?.edge == nil { open(item) } else { openCard(item) }
    }

    func closeCard() {
        // Behind an edge a card goes back by itself, so what was typed in it waits for the next time.
        if let card, card.heads != nil, card.reply.superview != nil, !card.reply.stringValue.isEmpty {
            side.drafts[card.session] = card.reply.stringValue
        }
        card?.close()
        card = nil
    }

    private func goAway() {
        lastLook = nil   // the panel is still up while it fades, so if it's wanted back, it's laid out again
        closeCard()
        tip?.hide()
        side.hovering?.invalidate()
        side.watching?.invalidate()
        side.lasting?.invalidate()
        guard let panel, panel.isVisible else { return }
        guard animates else {
            panel.alphaValue = 0
            panel.orderOut(nil)
            return
        }
        panel.fadeOut { [weak self] in self?.wanted == true }
    }

    private var wanted: Bool {
        hiddenUntil == nil
            && StripModel.shows(state.items, mode: state.mode, comesFor: state.comesFor, front: front())
    }

}
