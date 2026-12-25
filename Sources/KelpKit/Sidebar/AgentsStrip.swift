// The chats' list beside a web page, narrowed to a strip: each chat's logo with its name under it. Under the pointer it
// opens into a list over what is beside it, and every row stays where it was.
import AppKit
import Core
import DesignKit
import WorkbenchKit

@MainActor
final class AgentsStrip: NSView {
    /// How wide its column is: its card, and the gap at the window's edge.
    static let width: CGFloat = 78
    private let list: SidebarController
    private let card = SidebarCard(), scroll = SidebarScrollView(), page = FlippedView()
    private(set) var rows: [StripRow] = []
    private lazy var wide = widthAnchor.constraint(equalToConstant: Self.width - Card.gap)
    /// How wide it opens: as the list it stands for.
    var opens: CGFloat = 0
    private(set) var isOpen = false
    private let rest = Debounce()

    init(_ list: SidebarController) {
        self.list = list
        super.init(frame: .zero)
        wantsLayer = true
        wide.isActive = true
        pin(card)
        card.pin(scroll)
        scroll.documentView = page
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        _ = trackPointer(.activeInKeyWindow)
        for list in [list, list.chats].compactMap({ $0 }) { list.onRows = { [weak self] in self?.reload() } }
        let app = list.app
        track(owner: self) {
            Values(app.themes.look, SidebarInk.of(app))
        } changed: { [weak self] _ in
            self?.card.look = app.themes.look
            self?.remake()
        }
        track(owner: self, now: false) {
            Values(app.workbench.shownSessions, app.workbench.sight, app.workbench.focusedTab, app.workbench.page)
        } changed: { [weak self] _ in
            self?.reload()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The rows of the list that stand in the strip. A group's heading has none, as its chats stand for it, nor have
    /// chats put aside, files and pages.
    private var listed: [(list: SidebarController, node: SidebarController.Node)] {
        [list, list.chats].compactMap { $0 }.flatMap { list in
            (0..<list.outline.numberOfRows).compactMap { row in
                guard let node = list.outline.item(atRow: row) as? SidebarController.Node else { return nil }
                if let above = list.outline.parent(forItem: node) as? SidebarController.Node, above.kind == .parked {
                    return nil
                }
                let stands =
                    switch node.kind {
                    case .project, .agent, .screen: true
                    case .workspace: node.children.isEmpty
                    case .host, .parked, .older, .files, .file, .pages, .page: false
                    }
                return stands ? (list, node) : nil
            }
        }
    }

    /// Makes the rows again when others stand in the strip, and shows how each one is now.
    func reload() {
        let shown = listed
        if rows.dropFirst().map(\.node) != shown.map(\.node) { return remake() }
        rows.forEach { $0.update() }
    }
    private func remake() {
        rows.forEach { $0.removeFromSuperview() }
        rows = [StripRow(nil, list)] + listed.map { StripRow($0.node, $0.list) }
        rows.forEach {
            page.addSubview($0)
            $0.isOpen = isOpen
            $0.update()
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let inset = Metrics.rowPlateInset, tall = StripRow.height
        page.setFrameSize(
            NSSize(width: bounds.width, height: max(CGFloat(rows.count) * tall + 2 * inset, scroll.contentSize.height)))
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(
                x: inset, y: inset + CGFloat(index) * tall, width: max(bounds.width - 2 * inset, 0), height: tall)
        }
    }

    override func mouseEntered(with event: NSEvent) { rest.after(Motion.edgeRest) { [weak self] in self?.open(true) } }
    override func mouseExited(with event: NSEvent) {
        rest.cancel()
        open(false)
    }

    /// Opens the strip into the list, or closes it.
    func open(_ on: Bool) {
        guard on != isOpen else { return }
        isOpen = on
        card.isOver = on
        shadow = on ? .floating : nil
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(on ? Motion.base : Motion.fast)
            ctx.timingFunction = on ? Motion.soft : CAMediaTimingFunction(name: .easeIn)
            ctx.allowsImplicitAnimation = true
            wide.constant = on ? max(opens, Self.width) - Card.gap : Self.width - Card.gap
            rows.forEach { $0.isOpen = on }
            superview?.layoutSubtreeIfNeeded()
        }
    }
}

/// A row of the strip: the logo or the icon with its name under it, or in the open strip beside it, with how the chat
/// is doing at the end. Without a node, it starts a chat.
@MainActor
final class StripRow: PointerControl {
    static var height: CGFloat { TextSize.of(Metrics.rowTwoLine) }
    let node: SidebarController.Node?
    private let list: SidebarController
    private var app: AppModel { list.app }
    private let ink: SidebarInk
    let face = AgentFace(side: Metrics.iconSlot)
    /// The name under the icon, the name beside it, and the state's words.
    private let under = RowLabel(labelWithString: ""), beside = RowLabel(labelWithString: "")
    let words = RowLabel(labelWithString: "")
    /// The line under the name of the row you're on.
    private let line = CALayer()
    private lazy var hint = DropHint()

    init(_ node: SidebarController.Node?, _ list: SidebarController) {
        (self.node, self.list, ink) = (node, list, .of(list.app))
        super.init(frame: .zero)
        layer?.cornerRadius = Metrics.radiusSM
        under.font = .ui(TextSize.micro)
        under.alignment = .center
        beside.font = ink.font
        (words.font, words.textColor) = (.ui(TextSize.caption), ink(.dim))
        for label in [under, beside, words] {
            label.lineBreakMode = .byTruncatingTail
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        addSubview(face)
        layer?.addSublayer(line)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        registerForDraggedTypes([.chatGift, .kelpTab])
        onClick = { [weak self] in self?.act() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func act() {
        if let node { list.pick(node) } else { app.extensions.run("workspace.new") }
    }
    override func menu(for event: NSEvent) -> NSMenu? { node.flatMap(list.menu) }

    var isOpen = false {
        didSet {
            (under.animator().alphaValue, beside.animator().alphaValue) = isOpen ? (0, 1) : (1, 0)
            words.animator().alphaValue = isOpen ? 1 : 0
            toolTip = isOpen ? nil : beside.stringValue
            needsLayout = true
        }
    }
    /// Whether the row is the one you're on, and in sight.
    private(set) var isOn = false

    /// Shows how the row's chat, project or screen is now.
    func update() {
        var color = ink(.full), mark: Session?
        var name = String(localized: "New Chat"), short: String?
        var state = app.extensions.keyText("workspace.new") ?? ""
        switch node?.kind {
        case .agent(let id)?:
            guard let session = app.session(id) else { return }
            let image = app.catalog.icon(session.agent, size: Metrics.iconSlot), paused = session.status == .paused
            face.image = paused ? image.map(app.agentIcons.grey) : image
            face.alphaValue = paused ? SidebarCell.pausedLogo : 1
            (name, color, mark) = (app.catalog.displayName(session), SidebarCell.nameColor(session, ink), session)
        case .project(let id)?:
            guard let repo = app.repo(id) else { return }
            ProjectIcon.show(repo.path, in: face.logo, app: app, glows: false)
            name = app.projectName(id) ?? repo.name
            mark = node.flatMap { SidebarCell.pressing($0.hidden.compactMap(app.session)).first }
        case .workspace(let id)?:
            guard let group = app.worktree(id) else { return }
            face.image = SidebarCell.groupIcon(
                onBranch: group.path != app.repo(group.repoId)?.path, own: list.isOwnScreen(id))
            name = group.displayName
        case .screen(let uri)?:
            face.image = app.extensions.ownScreen(uri)?.icon
            name = app.extensions.ownScreen(uri)?.title ?? ""
            if uri == TabURI.overview { (mark, short) = (app.workbench.overviewChat, String(localized: "Overview")) }
        default: face.image = .symbol("plus")
        }
        face.logo.contentTintColor = ink(.dim)
        face.mark.status = mark.flatMap { $0.cornerStatus ?? ($0.worksNow ? .working : nil) }
        if let mark { face.mark.follow(mark) }
        face.cut()
        if node != nil {
            state = face.mark.status.map { $0 == .waiting ? String(localized: "Needs you") : $0.words } ?? ""
        }
        for label in [under, beside] { (label.stringValue, label.textColor) = (name, color) }
        if let short { under.stringValue = short }
        words.stringValue = state
        isOn =
            app.workbench.chatsInSight && node.map { list.outline.isRowSelected(list.outline.row(forItem: $0)) } == true
        line.backgroundColor = color.cgColor
        line.isHidden = !isOn
        toolTip = isOpen ? nil : name
        setAccessibilityLabel([name, node == nil ? "" : state].filter { !$0.isEmpty }.joined(separator: ", "))
        setAccessibilityValue(isOn ? String(localized: "Selected") : nil)
        needsLayout = true
    }

    /// The icon keeps its place across the row when the strip opens, so only the name moves.
    override func layout() {
        super.layout()
        let icon = Metrics.iconSlot, closed = AgentsStrip.width - Card.gap - 2 * Metrics.rowPlateInset
        let low = under.intrinsicContentSize.height, block = icon + Metrics.lineGap + low
        let left = ((closed - icon) / 2).rounded()
        face.setFrameOrigin(
            NSPoint(
                x: left,
                y: ((bounds.height - (isOpen ? icon : block)) / 2 + (isOpen ? 0 : low + Metrics.lineGap)).rounded()))
        // The field's own margins lie outside the row, for the name to have all of its width.
        under.frame = NSRect(
            x: -Metrics.iconGap, y: ((bounds.height - block) / 2).rounded(), width: closed + 2 * Metrics.iconGap,
            height: low)
        let tall = beside.intrinsicContentSize.height, start = left + icon + Metrics.gapWide
        let end = words.width(of: words.stringValue)
        words.frame = NSRect(
            x: bounds.width - Metrics.gap - end, y: ((bounds.height - words.intrinsicContentSize.height) / 2).rounded(),
            width: end, height: words.intrinsicContentSize.height)
        beside.frame = NSRect(
            x: start, y: ((bounds.height - tall) / 2).rounded(),
            width: max(words.frame.minX - Metrics.gap - start, 0), height: tall)
        let label = isOpen ? beside : under
        let text = min(label.attributedStringValue.size().width, label.frame.width - 2 * Metrics.iconGap)
        CATransaction.still {
            line.frame = NSRect(
                x: isOpen ? label.frame.minX + Metrics.iconGap : label.frame.midX - text / 2,
                y: label.frame.minY - Metrics.hairline, width: text, height: Metrics.underline)
        }
    }

    // MARK: a page, or a part of one, dropped on a chat

    // Limit: files from Finder are dropped on the open list, not here.
    private func gift(_ drag: NSDraggingInfo) -> (gift: ChatGift, chat: String)? {
        guard case .agent(let chat)? = node?.kind, let gift = app.workbench.gift(on: drag.draggingPasteboard),
            gift.goes(to: chat)
        else { return nil }
        return (gift, chat)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard gift(sender) != nil else { return [] }
        if hint.superview == nil { addSubview(hint) }
        hint.layer?.cornerRadius = Metrics.radiusSM
        hint.show(bounds, as: .over)
        return sender.draggingSourceOperationMask
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { hint.hide() }
    override func draggingEnded(_ sender: NSDraggingInfo) { hint.hide() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let drop = gift(sender) else { return false }
        drop.gift.give(to: drop.chat)
        return true
    }
}

extension SidebarController {
    /// Opens what a row stands for, as a click on it does.
    func pick(_ node: Node) {
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        if outline.selectedRowIndexes == [row] { return open(row: node) }
        outline.selectRowIndexes([row], byExtendingSelection: false)
    }
    /// The menu of a row that isn't seen.
    func menu(_ node: Node) -> NSMenu? { outline.menu(forRow: outline.row(forItem: node)) }
    /// Whether the workspace is its project's own screen.
    func isOwnScreen(_ id: String) -> Bool {
        guard let node = workspaceNode(id) else { return false }
        return (outline.parent(forItem: node) as? Node)?.workspace == id
    }
}
