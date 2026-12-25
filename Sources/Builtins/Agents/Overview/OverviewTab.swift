import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// The "overview:" screen: the page, and while its agent can be talked to here (`SettingKeys.overviewTalk`), a field at
/// its top. What is typed there goes to one chat for every project, whose terminal opens beside the page as an
/// ordinary pane. Closed, the chat goes on, and it opens again by itself once it asks, fails or has an answer.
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
        field.onSend = { [weak self] in self?.send($0) }
        field.who.onClick = { [weak field, app] in field?.who.popUpMenuBelow(OverviewMenu.answers(app)) }
        track(owner: self) { [app] in
            Values(app.workbench.overviewChat, app.workbench.chatBeside, app.settings[SettingKeys.overviewTalk])
        } changed: { [weak self] _ in
            self?.update()
        }
        // It opens by itself once, as the news comes, so it can be closed while it still asks. What it says by itself
        // as planned is news on the page instead (`OverviewModel.told`). This is apart
        // from what shows the pane, which wouldn't see a change made in its own turn.
        track(owner: self) { [app] in
            app.workbench.overviewChat.map { Self.opens($0, app) } == true
        } changed: { [weak self] news in
            guard let self, news, split.window != nil else { return }
            app.workbench.chatBeside = app.workbench.overviewChat?.id
        }
        track(owner: self) { [app] in
            app.settings[SettingKeys.overviewAgent]
        } changed: { [weak self] agent in
            self?.answers(agent)
        }
        // A step into Today takes the keyboard from the field, which isn't there, so Esc is heard; the step back gives
        // it back.
        track(owner: self) { [place] in
            place.fromNow
        } changed: { [weak self] inside in
            guard let self, page.window != nil else { return }
            if inside { page.window?.makeFirstResponder(page) } else if place.page == .now { focusField() }
        }
    }

    /// Whether it's talked to from the Mac too, and not only from a phone.
    private static func talksHere(_ app: AppModel) -> Bool {
        app.settings[SettingKeys.overviewTalk] == "everywhere"
    }

    /// Whether the chat opens by itself: it asks, failed or has answered the user.
    static func opens(_ chat: Session, _ app: AppModel) -> Bool {
        chat.wantsYou && (chat.shownStatus != .done || chat.planned(app) == nil)
    }

    /// Whether the page has its field: it steps aside for the prompt of the chat open beside it.
    static func showsField(_ app: AppModel) -> Bool {
        talksHere(app) && app.workbench.chatBeside.flatMap(app.session) == nil
    }

    /// Without the field, coming here is the way to a chat that a phone started.
    func focus() {
        if let chat = app.workbench.overviewChat, Self.opens(chat, app) || !Self.talksHere(app) {
            app.workbench.chatBeside = chat.id
        }
        update()
        if let pane { pane.focus() } else { focusField() }
    }
    private func focusField() { if Self.showsField(app) { field.focus() } }

    /// Names who answers in the field. Another agent's chat open beside the page goes, so what is typed next is typed
    /// in the field and reaches the one picked; one at work or with a question open is finished first.
    private func answers(_ agent: String) {
        field.show(app.catalog.name(agent), icon: app.catalog.icon(agent, size: TextSize.of(Metrics.markMenu)))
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
        focusField()
    }

    /// Sends what's typed. It stays in the field until the chat has it, so a refusal loses nothing. While the chat asks
    /// something it opens instead, because the words would answer its question.
    func send(_ text: String) {
        guard !field.sending else { return }
        if let chat = app.workbench.overviewChat, chat.status == .waiting {
            app.workbench.chatBeside = chat.id
            return
        }
        field.sending = true
        Task {
            defer { field.sending = false }
            guard let chat = await app.call(OverviewSend(text: text)) else { return }
            field.text = ""
            app.upsert(chat)
            app.workbench.chatBeside = chat.id
            update()
            pane?.focus()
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

/// What is asked at the top of the page: "❯ Ask or start something", who reads it (a menu), and Send, which ↩ does too.
/// `FieldBox` draws the box round it.
@MainActor
final class OverviewField: NSView, NSTextFieldDelegate {
    private let input = NSTextField()
    let who = TextButton("")
    private var wantsFocus = false
    var onSend: ((String) -> Void)?
    var text: String {
        get { input.stringValue }
        set { input.stringValue = newValue }
    }
    /// True while the chat is being given what was typed.
    var sending = false { didSet { input.isEditable = !sending } }

    init() {
        super.init(frame: .zero)
        let font = NSFont.uiMono(TextSize.body), prompt = NSTextField(labelWithString: "❯")
        let hint = String(localized: "Ask or start something")
        for part in [prompt, input] { part.font = font }
        prompt.textColor = .secondaryLabelColor
        prompt.setAccessibilityElement(false)
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.placeholderAttributedString = NSAttributedString(
            string: hint, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        input.setAccessibilityLabel(hint)
        input.cell?.isScrollable = true
        input.cell?.wraps = false
        input.delegate = self
        // The words have the room that's left. Without this a field that can't be edited, as while it sends, is as wide
        // as its text.
        input.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        who.pullsDown = true
        who.imagePosition = .imageLeading
        who.imageHugsTitle = true
        who.toolTip = String(localized: "Answered by")
        let send = IconButton(.symbol("arrow.up"), tip: String(localized: "Send")) { [weak self] in self?.submit() }
        let row = NSStackView(views: [prompt, input, who, send])
        row.spacing = Metrics.gapWide
        row.distribution = .fill
        pin(row)
        setContentHuggingPriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func show(_ agent: String, icon: NSImage?) {
        who.words = agent
        who.image = icon
        who.setAccessibilityLabel(String(localized: "Answered by") + ": " + agent)
    }

    /// Types here, at once or as soon as the page shows the field.
    func focus() {
        wantsFocus = window == nil
        window?.makeFirstResponder(input)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, wantsFocus { focus() }
    }

    private func submit() { if !text.allSatisfy(\.isWhitespace) { onSend?(text) } }

    /// A click anywhere on the line types in it.
    override func mouseDown(with event: NSEvent) { focus() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
        submit()
        return true
    }
}
