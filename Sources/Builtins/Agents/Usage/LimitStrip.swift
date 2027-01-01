import AppKit
import Core
import CoreUsage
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

    /// Asks the daemon to type "continue" a minute after the reset (`LimitHit.goesOnAt`), or now when the reset has
    /// passed. A paused agent is woken by a message instead. Returns whether the daemon took it.
    @MainActor static func continueLater(_ session: Session, _ app: AppModel) async -> Bool {
        guard let hit = session.limitHit, let reset = hit.resetAt else { return false }
        guard reset <= Date() else {
            return await app.call(SessionContinueAt(id: session.id, at: hit.goesOnAt)) != nil
        }
        if await app.quiet(SessionContinueAt(id: session.id, at: Date())) != nil { return true }
        return await app.call(SessionSend(id: session.id, text: "continue", enter: true)) != nil
    }

    /// What a stopped chat's row says: "Codex hit its 5-hour limit. It resets at 3:41 PM, in 2h 10m."
    static func sentence(_ name: String, _ session: Session, now: Date = Date()) -> String {
        let title = title(name, session, now: now) + "."
        guard let reset = session.limitHit?.resetAt, reset > now else { return title }
        let time = LimitForecast.duration(reset.timeIntervalSince(now))
        return title + " " + String(localized: "It resets at \(clock(reset, now: now)), in \(time).")
    }

    /// What stands under the strip's title. `short`, for a narrow pane, says only when the limit resets, if that is
    /// known.
    static func detail(_ session: Session, short: Bool = false, now: Date = Date()) -> String {
        if let at = continues(session) {
            return String(localized: "It goes on at \(clock(at, now: now)) by itself, even with its window closed.")
        }
        guard let at = session.limitHit?.resetAt, at > now else {
            return String(localized: "The work so far stays in this tab.")
        }
        let clock = clock(at, now: now), time = LimitForecast.duration(at.timeIntervalSince(now))
        return short
            ? String(localized: "It resets at \(clock), in \(time).")
            : String(localized: "Resets at \(clock), in \(time). The work so far stays in this tab.")
    }
}

/// A strip over the bottom of an agent's terminal, shown when a plan limit stopped the agent. It offers to go on in
/// another agent, or in this one at the reset. It floats over the terminal instead of beside it, so the agent's TUI
/// keeps its size; the chat ends above it (`PaneFoot`). ✕ puts the strip away, but the agent's row still says that the
/// limit stopped it until the agent does something else.
@MainActor
final class LimitStrip: NSView {
    /// What of the strip's row the clock, the ✕ and the gaps take.
    private static let edges = 2 * Metrics.inset + 2 * Metrics.control + 3 * Metrics.gapWide
    private let app: AppModel, id: String
    private let title = NSTextField(wrappingLabelWithString: ""), detail = NSTextField(wrappingLabelWithString: "")
    private let handOff = NSComboButton(title: "", menu: NSMenu(), target: nil, action: nil)
    private lazy var later = NSButton(title: "", target: self, action: #selector(laterTapped))
    private lazy var cancel = NSButton(
        title: String(localized: "Cancel"), target: self, action: #selector(cancelTapped))
    /// Has every chat go on after its limit, as this one will.
    private lazy var always = NSButton(
        checkboxWithTitle: String(localized: "After every limit"), target: self, action: #selector(alwaysTapped))
    private let buttons = NSStackView()
    /// The clock, the words, the buttons where there is room, and the ✕; `rows` has it over the buttons elsewhere.
    private let row = NSStackView()
    private lazy var rows = NSStackView.column([row, buttons], spacing: Metrics.gapWide)
    private var takers: [LimitStop.Taker] = [], taker: String?
    private var arrangedFor: CGFloat = 0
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
            app.settings[SettingKeys.continueAfterLimit]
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
        let words = NSStackView.column([title, detail], spacing: Metrics.lineGap)
        handOff.target = self
        handOff.action = #selector(handOffTapped)
        for b in [later, cancel] { b.bezelStyle = .push }
        let close = IconButton(.symbol("xmark"), tip: String(localized: "Dismiss")) { [weak self] in
            guard let self else { return }
            Task { [app = self.app, id = self.id] in await app.call(SessionSettleLimit(id: id)) }
        }
        close.linesUpDrawn = true   // its glyph ends where the buttons under it do
        for view in [mark, words, close] { row.addArrangedSubview(view) }
        row.distribution = .fill
        buttons.setViews([handOff, always, later, cancel], in: .trailing)
        words.setHuggingPriority(.init(1), for: .horizontal)   // it has the room the others leave
        rows.alignment = .trailing
        row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        // The pane holds its width at 251, so nothing here asks for more, or the strip pushed the divider beside it.
        // The words ask for the least: they wrap before a button is cut.
        for stack in [row, rows, buttons] {
            stack.spacing = Metrics.gapWide
            stack.setClippingResistancePriority(.init(2), for: .horizontal)
        }
        for label in [title, detail] { label.setContentCompressionResistancePriority(.init(1), for: .horizontal) }
        let plate = NSView(), inset = Metrics.inset
        plate.pin(rows, inset: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        pin(FloatingCard(plate))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        update()
    }

    override func layout() {
        super.layout()
        if bounds.width != arrangedFor { arrange() }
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
        let arriving = isHidden, waiting = session.continueAt != nil
        var stopped = session
        stopped.continueAt = nil   // the line under it says when it goes on
        title.stringValue = LimitStop.title(app.catalog.displayName(session), stopped, now: now)
        takers = waiting ? [] : LimitStop.takers(for: session, app)
        let first = LimitStop.pick(takers)
        taker = first?.id
        handOff.isHidden = first == nil
        handOff.title = first.map(LimitStop.handOffTitle) ?? ""
        later.title = waiting ? "" : LimitStop.laterTitle(session, now: now) ?? ""
        for view in [always, cancel] { view.isHidden = !waiting }
        always.state = app.settings[SettingKeys.continueAfterLimit] ? .on : .off
        arrange()
        showing(true)
        guard arriving else { return }
        isHidden = false
        comeIn()   // filled in first, so it rises at its height
    }

    /// Fits the strip to its pane's width. Where the buttons don't leave the words enough of the row they go under
    /// them, and the second one into the first one's menu if that line is too short for both.
    /// Limit: in Russian, the longest, the button left stands out by up to 10 points in a pane under 208.
    private func arrange() {
        guard let session = app.session(id) else { return }
        arrangedFor = bounds.width
        later.isHidden = later.title.isEmpty
        let asked = buttons.lineWidth, room = bounds.width - Self.edges - asked
        let beside = asked < 0 || room >= TextSize.of(Metrics.wordsRoom)
        detail.stringValue = LimitStop.detail(session, short: !beside)
        let inMenu = !handOff.isHidden && !later.isHidden && asked > bounds.width - 2 * Metrics.inset
        if inMenu { later.isHidden = true }
        handOff.menu = menu(later: inMenu)
        let isLong = !always.isHidden && asked > bounds.width - 2 * Metrics.inset   // so the tick stands over Cancel
        buttons.orientation = isLong ? .vertical : .horizontal
        buttons.alignment = isLong ? .trailing : .centerY
        guard beside != (buttons.superview === row) else { return }
        if beside { row.insertArrangedSubview(buttons, at: 2) } else { rows.addArrangedSubview(buttons) }
    }

    private func menu(later: Bool) -> NSMenu {
        let menu = NSMenu()
        for taker in takers {
            let item = menu.add(taker.name) { [weak self] in self?.hand(to: taker.id) }
            item.show(app.catalog.icon(taker.id))
            if let used = taker.used { item.badge = NSMenuItemBadge(string: "\(Int(used.rounded()))%") }
        }
        if later {
            menu.addItem(.separator())
            menu.add(self.later.title) { [weak self] in self?.laterTapped() }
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

    @objc private func alwaysTapped() { app.settings.set(SettingKeys.continueAfterLimit, always.state == .on) }

    @objc private func cancelTapped() {
        let app = app, id = id
        Task { await app.call(SessionContinueAt(id: id, at: nil)) }
    }
}
