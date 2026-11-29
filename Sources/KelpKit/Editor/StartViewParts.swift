// The start view's parts: its boxes, cards, rows, the Run group, and what to install when no agent is found.
import Agents
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// A rounded box in the system's grouped style: a soft fill and a hairline.
@MainActor
final class StartBox: NSView {
    private let radius: CGFloat
    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.fillRest.cgColor
    }
}

/// Choices in one grouped box, like a Settings list, with a line between rows. With `columns: 2`, there are two to a
/// row. A line starts at its row's label and ends at the row's trailing inset, as in grouped lists on macOS, and only
/// where another row comes under it.
@MainActor
final class StartCard: NSView {
    /// The distance from the card's edge to its rows' highlight.
    static let inset: CGFloat = 4

    init(rows: [NSView], columns: Int = 1) {
        super.init(frame: .zero)
        let box = StartBox(radius: Metrics.radiusXL)   // the card
        let lines = stride(from: 0, to: rows.count, by: columns).map { first in
            (first..<first + columns).map { $0 < rows.count ? rows[$0] : nil }
        }
        var views: [NSView] = []
        for (index, line) in lines.enumerated() {
            if index > 0 { views.append(Self.pair(line.map { $0 == nil ? NSView() : Self.separator() })) }
            views.append(columns == 1 ? line[0] ?? NSView() : Self.pair(line.map { $0 ?? NSView() }))
        }
        let list = NSStackView(views: views)
        list.orientation = .vertical
        list.spacing = 0
        list.edgeInsets = NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        pin(box)
        pin(list)
        for view in views {
            view.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -2 * Self.inset).isActive = true
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A line's columns, side by side as the rows' are.
    private static func pair(_ views: [NSView]) -> NSView {
        guard views.count > 1 else { return views[0] }
        let pair = NSStackView(views: views)
        pair.distribution = .fillEqually
        pair.spacing = inset
        return pair
    }

    /// The line under one row: from its label to its trailing inset.
    private static func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        let room = NSView()
        room.pin(line, inset: NSEdgeInsets(top: 0, left: StartRow.labelInset, bottom: 0, right: StartRow.inset))
        return room
    }
}

/// What the run chip runs, and its list, under a heading of their own. The group is hidden while the project offers
/// nothing to run, and it follows the files as they're read.
@MainActor
final class RunGroup: NSStackView {
    let head = StartView.heading(String(localized: "Run"))

    init(app: AppModel, workspace wid: String) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = Metrics.gap
        // Rebuild the rows when what they say changes.
        track(owner: self) {
            (app.extensions.all.runs?.choices(wid) ?? []).map { [$0.title, $0.help ?? "", $0.key?.description ?? ""] }
        } changed: { [weak self] _ in
            self?.show(app.extensions.all.runs?.choices(wid) ?? [])
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(_ run: [NewTabChoices.Action]) {
        settleInPage {
            hideInPage(run.isEmpty)
            let card = StartCard(rows: run.map(StartRow.init), columns: 2)
            setViews([head, card], in: .top)
            head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: StartView.headInset).isActive = true
            card.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
    }
}

extension NSView {
    /// `settle` in the start page this view is a part of.
    func settleInPage(_ change: () -> Void) {
        guard let page = superview as? NSStackView else { return change() }
        page.settle(change)
    }

    /// Hides or shows this part of the start page in a `settle`. A part that hides leaves its picture fading where it
    /// stood (`Motion.base`) while the parts after it slide up, so it doesn't vanish from under them. Call it before
    /// the part's content changes, so the picture is of what it showed.
    func hideInPage(_ hidden: Bool) {
        if hidden, !isHidden, let page = superview { leaveGhost(in: page) }
        isHidden = hidden
    }
}

extension NSStackView {
    /// Runs `change`, which shows, hides or resizes parts of the start page after the page was drawn (what comes late:
    /// Templates from the file, Run, the plans). The parts after it slide to their new places (`Motion.appear`) instead
    /// of jumping, and a part that wasn't there fades in.
    func settle(_ change: () -> Void) {
        guard window != nil else { return change() }
        let before = arrangedSubviews.map { ($0, $0.isHidden, $0.placeInWindow) }
        change()
        superview?.layoutSubtreeIfNeeded()
        for (view, wasHidden, place) in before where !view.isHidden {
            guard wasHidden else {
                view.slide(from: place)
                continue
            }
            guard !Motion.reduced else { continue }
            view.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = Motion.appear
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)   // what comes in eases out
                view.animator().alphaValue = 1
            }
        }
    }
}

/// One action row: a symbol, a title, a detail and its shortcut on the right; it highlights on hover.
@MainActor
final class StartRow: PointerControl {

    /// The distance from the edge of the row's highlight to its icon, as a palette row's (`QuickOpenCell`).
    static let inset = Metrics.gapWide
    /// The distance from the edge of the row's highlight to its label: past the icon's frame and the gap after it.
    static let labelInset = inset + Metrics.iconButton + Metrics.gapWide

    convenience init(_ a: NewTabChoices.Action) {
        self.init(image: .symbol(a.symbol), title: a.title, shortcut: a.key.map(KeyBindings.display), action: a.run)
        toolTip = a.help
    }

    init(image: NSImage?, title: String, detail: String? = nil, shortcut: String?, action: @escaping () -> Void) {
        super.init(frame: .zero)
        onClick = action
        layer?.cornerRadius = Metrics.radiusMD
        let icon = NSImageView(image: image ?? NSImage())
        icon.symbolConfiguration = .chrome(Metrics.iconLarge)
        icon.contentTintColor = .secondaryLabelColor   // symbols only; real icons keep their colors
        let label = NSTextField(labelWithString: title)
        label.font = .ui(TextSize.body)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let more = NSTextField(labelWithString: detail ?? "")
        more.textColor = .secondaryLabelColor
        more.font = .ui(TextSize.row)
        more.lineBreakMode = .byTruncatingTail
        more.setContentCompressionResistancePriority(.init(240), for: .horizontal)   // the name wins
        let key = NSTextField(labelWithString: shortcut ?? "")
        key.textColor = .secondaryLabelColor
        key.font = .ui(TextSize.caption)   // a key hint
        let row = NSStackView(views: [icon, label, NSView(), more, key])
        row.spacing = Metrics.gapWide
        row.detachesHiddenViews = true
        more.isHidden = detail == nil
        key.isHidden = shortcut == nil
        row.edgeInsets = NSEdgeInsets(top: 0, left: Self.inset, bottom: 0, right: Self.inset)
        pin(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.rowCard)),
            icon.widthAnchor.constraint(equalToConstant: Metrics.iconButton)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

}

/// The project's group templates (`LayoutTemplates`), shown first on an empty screen: the ones saved here, then the
/// .kelp.yaml's templates once that file is read (and trusted). A click arranges this screen as the template says; the
/// list is hidden while there are none. A saved template's menu deletes it; a template from the file is changed in the
/// file.
@MainActor
final class TemplateGroup: NSStackView {
    let head = StartView.heading(String(localized: "Templates"))
    private let store: LayoutTemplates, workspace: Worktree

    init(app: AppModel, workspace worktree: Worktree) {
        store = LayoutTemplates(app: app)
        workspace = worktree
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = Metrics.gap
        show(file: [])
        Task { [weak self] in
            let file = await LayoutTemplates(app: app).fromFile(worktree)
            if !file.isEmpty { self?.settleInPage { self?.show(file: file) } }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show(file: [LayoutTemplate]) {
        let store = store, w = workspace, saved = store.all(w.repoId)
        hideInPage(saved.isEmpty && file.isEmpty)
        let rows = (saved.map { ($0, true) } + file.map { ($0, false) }).map { t, mine in
            let row = StartRow(
                image: .symbol("rectangle.split.2x1"), title: t.name, detail: store.summary(t), shortcut: nil
            ) {
                Task { await store.use(t, in: w.id) }
            }
            guard mine else { return row }
            row.menu = NSMenu()
            row.menu?.add(String(localized: "Delete Template…")) { [weak self] in
                Task {
                    let sure = await confirm(
                        String(localized: "Delete the template “\(t.name)”?"),
                        detail: String(localized: "The chats made from it stay as they are."),
                        action: String(localized: "Delete"), destructive: true)
                    guard sure else { return }
                    store.delete(t.name, in: w.repoId)
                    self?.settleInPage { self?.show(file: file) }
                }
            }
            return row
        }
        let card = StartCard(rows: rows)
        setViews([head, card], in: .top)
        head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: StartView.headInset).isActive = true
        card.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
}

extension NSMenu {
    /// The "N More" tile's menu: each agent, with its ⌘ stand-in "… in New Group" (a click on it is a ⌘-click, which
    /// `start` reads as "in a new group"), then the Agent Catalog.
    @MainActor static func moreAgents(
        _ agents: [AgentManifest], icon: (String) -> NSImage?, start: @escaping @MainActor (String) -> Void,
        catalog: @escaping @MainActor () -> Void
    ) -> NSMenu {
        let menu = NSMenu()
        let alternates = NSMenuItem.noteColumn(agents.map { NSMenu.inNewGroup($0.name) })
        for agent in agents {
            let go: @MainActor () -> Void = { start(agent.id) }
            let item = menu.add(agent.name, go)
            item.show(icon(agent.id))
            menu.addNewGroupAlternate(of: item, agent: agent.name, column: alternates, go)
        }
        menu.addItem(.separator())
        menu.add(String(localized: "Agent Catalog…"), catalog).show(.symbol("square.grid.2x2"))
        return menu
    }
}

extension StartView {
    /// The rows the start view shows when no agent is on this Mac, or on the remote project's host: what to install,
    /// then the catalog.
    static func installRows(_ app: AppModel, host: String?, onInstall: @escaping (AgentManifest) -> Void) -> [NSView] {
        let none = NSTextField(
            wrappingLabelWithString: host.map {
                String(
                    localized:
                        "No agent found on \($0). Install one: its installer runs in a terminal there, and the agent is offered when it’s done."
                )
            }
                ?? String(
                    localized:
                        "No agent found on this Mac. Install one: its installer runs in a terminal here, and the agent is offered when it’s done."
                ))
        none.textColor = .secondaryLabelColor
        var rows: [NSView] = [StartView.padded(none)]
        rows += app.catalog.suggested.map { agent in
            StartRow(
                image: app.catalog.icon(agent.id, size: 20), title: agent.name, detail: app.catalog.about(agent.id),
                shortcut: nil
            ) {
                onInstall(agent)
            }
        }
        // Installing, updating and setting up agents is the catalog's (Settings), not something the "+" menu starts.
        rows.append(
            StartRow(image: .symbol("square.grid.2x2"), title: String(localized: "Agent Catalog…"), shortcut: nil) {
                SettingsWindow.show(app, section: "catalog")
            })
        return rows
    }
}
