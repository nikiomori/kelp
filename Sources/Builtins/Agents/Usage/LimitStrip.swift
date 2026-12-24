import AppKit
import Core
import DesignKit
import KelpKit

/// Works out which agents could go on with the work of a session a plan limit stopped, and what to say under the
/// strip's title.
extension LimitStop {
    struct Taker: Equatable { var id: String, name: String, used: Double? }

    /// Returns the installed agents other than this one and those whose plan is used up. The agent with the most room
    /// comes first, and agents without a plan's numbers come last.
    static func takers(_ agents: [(id: String, name: String)], except: String?, used: [String: Double]) -> [Taker] {
        let open = agents.filter { $0.id != except && (used[$0.id] ?? 0) < 100 }.map {
            Taker(id: $0.id, name: $0.name, used: used[$0.id])
        }
        return open.enumerated().sorted { lhs, rhs in
            (lhs.element.used ?? 101, lhs.offset) < (rhs.element.used ?? 101, rhs.offset)
        }.map(\.element)
    }

    /// Picks the agent the button names: the first one under 90 %, or else the first without numbers, or else the one
    /// with the most room.
    static func pick(_ takers: [Taker]) -> Taker? {
        takers.first { ($0.used ?? 100) < 90 } ?? takers.first { $0.used == nil } ?? takers.first
    }

    /// Who could go on with a stopped session's work, the one its button names, and how full each plan is.
    @MainActor static func takers(for session: Session, _ app: AppModel) -> [Taker] {
        let used = (app.latest(LimitsEvent.self)?.usage.fresh() ?? []).reduce(into: [String: Double]()) {
            $0[$1.agent] = max($0[$1.agent] ?? 0, $1.limit.percent)
        }
        return takers(app.catalog.installed.map { ($0.id, $0.name) }, except: session.agent, used: used)
    }

    static func handOffTitle(_ taker: Taker) -> String { String(localized: "Continue in \(taker.name)") }

    /// "Continue at 3:41 PM", or "Continue" once the limit has reset. nil when the agent didn't say when it resets.
    static func laterTitle(_ session: Session, now: Date = Date()) -> String? {
        guard let reset = session.limitHit?.resetAt else { return nil }
        return reset <= now
            ? String(localized: "Continue") : String(localized: "Continue at \(clock(reset, now: now))")
    }

    /// Asks the daemon to type "continue" a minute after the reset, because a turn that goes on by itself has started
    /// by then. When the reset has passed, it sends "continue" now. Returns whether the daemon took it.
    @MainActor static func continueLater(_ session: Session, _ app: AppModel) async -> Bool {
        guard let reset = session.limitHit?.resetAt else { return false }
        return reset <= Date()
            ? await app.call(SessionSend(id: session.id, text: "continue", enter: true)) != nil
            : await app.call(SessionContinueAt(id: session.id, at: reset.addingTimeInterval(60))) != nil
    }

    /// What a stopped chat's row says: "Codex hit its 5-hour limit. It resets at 3:41 PM, in 2h 10m."
    static func sentence(_ name: String, _ session: Session, now: Date = Date()) -> String {
        let title = title(name, session, now: now) + "."
        guard let reset = session.limitHit?.resetAt, reset > now else { return title }
        let time = LimitForecast.duration(reset.timeIntervalSince(now))
        return title + " " + String(localized: "It resets at \(clock(reset, now: now)), in \(time).")
    }

    static func detail(_ session: Session, now: Date = Date()) -> String {
        if session.continueAt != nil {
            return String(
                localized: "Kelp types “continue” here a minute after the reset, even with its window closed.")
        }
        guard let at = session.limitHit?.resetAt, at > now else {
            return String(localized: "The work so far stays in this tab.")
        }
        return String(
            localized:
                "Resets at \(clock(at, now: now)), in \(LimitForecast.duration(at.timeIntervalSince(now))). The work so far stays in this tab."
        )
    }
}

/// A strip over the bottom of an agent's terminal, shown when a plan limit stopped the agent. It offers to go on in
/// another agent, or in this one at the reset. It floats over the terminal instead of beside it, so the agent's TUI
/// keeps its size. ✕ puts the strip away, but the agent's row still says the limit stopped it until the agent does
/// something else.
@MainActor
final class LimitStrip: NSView {
    private let app: AppModel, id: String
    private let title = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
    private let handOff = NSComboButton(title: "", menu: NSMenu(), target: nil, action: nil)
    private lazy var later = NSButton(title: "", target: self, action: #selector(laterTapped))
    private lazy var cancel = NSButton(
        title: String(localized: "Cancel"), target: self, action: #selector(cancelTapped))
    private var taker: String?
    private var watchingPlans = false
    private var clock: Task<Void, Never>?

    init(app: AppModel, session id: String) {
        self.app = app
        self.id = id
        super.init(frame: .zero)
        isHidden = true
        build()
        track(owner: self) { [app, id] in
            app.session(id)
        } changed: { [weak self] _ in
            self?.update()
        }
        track(owner: self) { [app] in
            app.latest(LimitsEvent.self)?.usage
        } changed: { [weak self] _ in
            self?.update()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        let mark = NSImageView(image: .symbol("clock", String(localized: "Stopped at its limit")))
        mark.symbolConfiguration = .chrome(Metrics.segmentPoint)
        mark.contentTintColor = .textOrange
        title.font = .ui(TextSize.body, weight: .semibold)
        detail.font = .ui(TextSize.caption)
        detail.textColor = .secondaryLabelColor
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        detail.lineBreakMode = .byWordWrapping   // a sentence isn't cut in the middle: it takes a second line
        detail.maximumNumberOfLines = 2
        let words = NSStackView.column([title, detail], spacing: Metrics.lineGap)
        handOff.target = self
        handOff.action = #selector(handOffTapped)
        for b in [later, cancel] { b.bezelStyle = .push }
        let close = IconButton(.symbol("xmark"), tip: String(localized: "Dismiss")) { [weak self] in
            guard let self else { return }
            Task { [app = self.app, id = self.id] in await app.call(SessionSettleLimit(id: id)) }
        }
        let row = NSStackView(views: [mark, words, handOff, later, cancel, close])
        row.spacing = Metrics.gapWide
        row.detachesHiddenViews = true
        // A card's inset all round, and the bar's to its last icon (the ✕) at the right.
        row.edgeInsets = NSEdgeInsets(
            top: Metrics.inset, left: Metrics.inset, bottom: Metrics.inset, right: Metrics.insetTrailing)
        // In a narrow pane the "Continue at" button hides first, then the hand-off button. The words are cut before
        // any button hides.
        row.setVisibilityPriority(.init(rawValue: 300), for: later)
        row.setVisibilityPriority(.init(rawValue: 400), for: handOff)
        // Below required, or the stack squeezes the buttons and never detaches them; above the words', so they're cut
        // before. Under the window's own size, or a narrow pane's strip widened the window.
        row.setClippingResistancePriority(.windowSizeStayPut - 10, for: .horizontal)
        pin(FloatingCard(row))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        update()
    }

    private func update() {
        let now = Date()
        // Out of the window it only stops watching, so a tab shown again doesn't greet the user with the strip rising.
        guard window != nil else { return showing(false) }
        guard let session = app.session(id), let hit = session.limitHit, hit.settled != true else {
            if !isHidden, let superview { leaveGhost(in: superview) }   // goes as it came, in two thirds of the time
            isHidden = true
            showing(false)
            return
        }
        let arriving = isHidden
        title.stringValue = LimitStop.title(app.catalog.displayName(session), session, now: now)
        detail.stringValue = LimitStop.detail(session, now: now)
        let waiting = session.continueAt != nil, laterTitle = LimitStop.laterTitle(session, now: now)
        let takers = waiting ? [] : LimitStop.takers(for: session, app)
        let first = LimitStop.pick(takers)
        taker = first?.id
        handOff.isHidden = first == nil
        handOff.title = first.map(LimitStop.handOffTitle) ?? ""
        handOff.menu = menu(takers)
        later.isHidden = waiting || laterTitle == nil
        later.title = laterTitle ?? ""
        cancel.isHidden = !waiting
        showing(true)
        guard arriving else { return }
        isHidden = false
        comeIn()   // filled in first, so it rises at its height
    }

    private func menu(_ takers: [LimitStop.Taker]) -> NSMenu {
        let menu = NSMenu()
        for taker in takers {
            let item = menu.add(taker.name) { [weak self] in self?.hand(to: taker.id) }
            item.show(app.catalog.icon(taker.id))
            if let used = taker.used { item.badge = NSMenuItemBadge(string: "\(Int(used.rounded()))%") }
        }
        return menu
    }

    /// While the strip is up, it keeps the plans' numbers fresh and redraws every 30 seconds, so "in 38 min" counts
    /// down to the reset, which no event announces.
    private func showing(_ on: Bool) {
        if on != watchingPlans {
            watchingPlans = on
            if on { app.watch(.limits) } else { app.unwatch(.limits) }
        }
        clock?.cancel()
        clock = nil
        guard on else { return }
        clock = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            self?.update()
        }
    }

    @objc private func handOffTapped() { if let taker { hand(to: taker) } }
    private func hand(to agent: String) {
        AgentActions(app).handoff(id, to: agent, full: false, send: true)
    }

    @objc private func laterTapped() {
        guard let session = app.session(id) else { return }
        Task { [app] in await LimitStop.continueLater(session, app) }
    }

    @objc private func cancelTapped() {
        let app = app, id = id
        Task { await app.call(SessionContinueAt(id: id, at: nil)) }
    }
}
