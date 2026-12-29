import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// The "overview:" screen: the page, and beside it, when the user opens it, the chat of the agent that manages the
/// goals and answers what is asked here. Closed, the chat goes on, and what it asks comes up on the page's stage.
@MainActor
final class OverviewTab: TabContent {
    let uri: String
    var view: NSView { split }
    let title = String(localized: "Agents Overview")
    let icon: NSImage? = .symbol("rectangle.3.group")
    private let app: AppModel
    private let split = OverviewSplit()
    let field: OverviewField
    let place = OverviewPlace()
    private let page: OverviewPageHost
    private(set) var pane: OverviewPane?

    init(uri: String, app: AppModel) {
        self.uri = uri
        self.app = app
        field = OverviewField()
        page = OverviewPageHost(OverviewView(app: app, place: place, field: field), place: place)
        split.addArrangedSubview(page)
        field.onType = { [place] in place.words = $0 }
        field.onStart = { [weak self] in self?.start($0) }
        field.onAsk = { [weak self] in self?.ask($0) }
        track(owner: self) { [app] in
            Values(app.workbench.overviewChat, app.workbench.chatBeside)
        } changed: { [weak self] _ in
            self?.update()
        }
        track(owner: self) { [app] in
            app.settings[SettingKeys.overviewAgent]
        } changed: { [weak self] agent in
            self?.answers(agent)
        }
        // What the user went to on the stage takes the keyboard, so ↩ and Esc are for it.
        track(owner: self) { [place] in
            place.steps
        } changed: { [page] _ in
            page.follow()
        }
    }

    /// Whether it's talked to from the Mac too, and not only from a phone.
    static func talksHere(_ app: AppModel) -> Bool { app.settings[SettingKeys.overviewTalk] == "everywhere" }

    /// The keyboard goes to the chat while it is open, to the question on the stage, or to the field when there is
    /// none.
    func focus() {
        update()
        if let pane { pane.focus() } else { focusPage() }
    }
    private func focusPage() {
        if Self.talksHere(app), OverviewNeed.all(app).isEmpty { field.focus() } else { page.focus() }
    }

    /// The chat open beside the page goes once another agent is picked to answer; one at work or with a question open
    /// is finished first.
    private func answers(_ agent: String) {
        guard let beside = app.workbench.chatBeside.flatMap(app.session), beside.agent != agent,
            ![.working, .waiting].contains(beside.status)
        else { return }
        closePane()
    }

    /// The pane is there while the chat is the one asked for (`Workbench.chatBeside`).
    private func update() {
        let beside = app.workbench.chatBeside.flatMap(app.session)
        if let pane, pane.session.sessionId != beside?.id {
            pane.removeFromSuperview()
            self.pane = nil
        }
        if let beside {
            if pane == nil { open(beside) }
            pane?.show(beside)
        }
    }

    private func open(_ chat: Session) {
        guard let made = OverviewPane(chat, app: app, onClose: { [weak self] in self?.closePane() }) else { return }
        pane = made
        split.open(made)
    }

    private func closePane() {
        app.workbench.chatBeside = nil
        update()
        focusPage()
    }

    /// Begins a goal with what's typed, and shows it. The words stay in the field until its agent has them, so a
    /// refusal loses nothing.
    func start(_ words: String) {
        let project = place.project(among: NewGoal.projects(app), last: NewGoal.last(app))
        send { [app, place, steps = place.steps] in
            guard let project, let goal = await app.call(TreeNew(repoId: project, words: words)) else { return false }
            if place.steps == steps { place.show(.goal(goal.id)) }   // or they went elsewhere meanwhile
            return true
        }
    }

    /// Only asks what's typed, and opens the chat that answers. While that chat asks something itself it opens instead,
    /// because the words would answer its question.
    func ask(_ words: String) {
        if let chat = app.workbench.overviewChat, chat.status == .waiting {
            app.workbench.chatBeside = chat.id
            return
        }
        send { [weak self, app] in
            guard let chat = await app.call(OverviewSend(text: words)) else { return false }
            app.upsert(chat)
            app.workbench.chatBeside = chat.id
            self?.update()
            self?.pane?.focus()
            return true
        }
    }

    private func send(_ work: @escaping @MainActor () async -> Bool) {
        guard !field.sending else { return }
        field.sending = true
        Task {
            defer { field.sending = false }
            guard await work() else { return }
            field.text = ""
            place.project = nil
        }
    }
}

/// The page and the chat beside it, with the line between them dragged to give either more room.
private final class OverviewSplit: NSSplitView, NSSplitViewDelegate {
    private static let pane: CGFloat = 400, narrowest: CGFloat = 280
    /// The pane's width as the user left it, for the next time it opens.
    private var width = OverviewSplit.pane
    private var placing = false

    init() {
        super.init(frame: .zero)
        isVertical = true
        dividerStyle = .thin
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func open(_ pane: NSView) {
        addArrangedSubview(pane)
        setHoldingPriority(.defaultLow - 1, forSubviewAt: 0)   // the page gives way when the window changes
        setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)
        placing = true
        place()
    }

    override func layout() {
        super.layout()
        place()
    }

    /// Puts the line where the pane has its width, once there is a width to share.
    private func place() {
        guard placing, bounds.width > 0, arrangedSubviews.count > 1 else { return }
        placing = false
        setPosition(bounds.width - min(width, bounds.width / 2) - dividerThickness, ofDividerAt: 0)
    }

    func splitView(_ split: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        max(proposed, min(Self.narrowest, bounds.width / 2))
    }
    func splitView(_ split: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        min(proposed, bounds.width - min(Self.narrowest, bounds.width / 2))
    }
    func splitViewDidResizeSubviews(_ notification: Notification) {
        // Only a drag of the line says how wide the user wants it.
        guard notification.userInfo?["NSSplitViewDividerIndex"] != nil, !placing, arrangedSubviews.count > 1 else {
            return
        }
        width = arrangedSubviews[1].frame.width
    }
}

/// The chat's pane beside the page: its agent's icon, "Overview" and Chat | Terminal over the chat in the view chosen,
/// with a pane's orange edge while it asks.
@MainActor
final class OverviewPane: NSView {
    let session: SessionTab
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: String(localized: "Overview"))
    private let ring = EdgeGlow.pane()

    init?(_ chat: Session, app: AppModel, onClose: @escaping () -> Void) {
        guard let session = SessionTab(uri: TabURI.session(chat.id), app: app) else { return nil }
        self.session = session
        super.init(frame: .zero)
        session.pane.onClose = { _ in onClose() }
        session.pane.onRestart = { pane in
            Task {
                guard let again = await app.call(SessionRestart(id: pane.sessionId)) else { return }
                app.upsert(again)
                app.workbench.chatBeside = again.id
            }
        }
        icon.image = session.icon
        icon.setContentHuggingPriority(.required, for: .horizontal)
        name.font = .ui(TextSize.body, weight: .medium)
        let close = IconButton(.symbol("xmark"), tip: String(localized: "Close")) { onClose() }
        let control = session.control.map { [$0.wide, $0.narrow] } ?? []
        let bar = Bar.content([icon, name], control + [close]), line = NSBox()
        line.boxType = .separator
        let column = NSStackView(views: [bar, line, session.view])
        column.orientation = .vertical
        column.spacing = 0
        column.alignment = .width
        pin(column)
        pin(ring)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            icon.heightAnchor.constraint(equalToConstant: Metrics.iconSlot)
        ])
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Under this width the switch is its one icon, so the name keeps its room.
    private static let narrow: CGFloat = 340
    override func layout() {
        session.control?.fit(small: bounds.width < Self.narrow)
        super.layout()
    }

    func show(_ chat: Session) {
        ring.show(session.badge?.attention, breathing: chat.status == .waiting)
        name.textColor = chat.status == .waiting ? .textOrange : .labelColor
    }
    func focus() { session.focus() }
}
