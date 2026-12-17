// The start view's parts: its groups of rows, the columns they stand in, a row, and what to install when no agent is
// found.
import Agents
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// Choices on the start page: a small grey heading and its rows under it, with no box and no lines between them.
@MainActor
class StartGroup: NSStackView {
    let head: NSTextField

    init(_ title: String) {
        head = .sectionTitle(title)
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Puts `rows` under the heading, in place of those there. Each is as wide as the group.
    func show(_ rows: [NSView]) {
        setViews([head] + rows, in: .top)
        setCustomSpacing(Metrics.gap, after: head)
        for row in rows { row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true }
    }
}

/// Two parts of the start page side by side, as wide as each other, or one under the other while the page is `narrow`.
@MainActor
final class StartColumns: NSStackView {
    static let apart: CGFloat = 32
    /// The room between the two when one is under the other.
    private let stacked: CGFloat
    private lazy var widths = arrangedSubviews.map { $0.widthAnchor.constraint(equalTo: widthAnchor) }

    init(_ left: NSView, _ right: NSView, stacked: CGFloat = 0) {
        self.stacked = stacked
        super.init(frame: .zero)
        addArrangedSubview(left)
        addArrangedSubview(right)
        place()
    }
    required init?(coder: NSCoder) { fatalError() }

    var narrow = false { didSet { if narrow != oldValue { place() } } }
    private func place() {
        orientation = narrow ? .vertical : .horizontal
        alignment = narrow ? .leading : .top
        distribution = narrow ? .fill : .fillEqually
        spacing = narrow ? stacked : Self.apart
        for width in widths { width.isActive = narrow }
    }
}

/// What the run chip runs, and its list, under a heading of their own. The group is hidden while the project offers
/// nothing to run, and it follows the files as they're read.
@MainActor
final class RunGroup: StartGroup {
    var narrow = false { didSet { columns?.narrow = narrow } }
    private var columns: StartColumns?

    init(app: AppModel, workspace wid: String) {
        super.init(String(localized: "Run"))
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
            let rows = run.map(StartRow.init)
            columns = rows.count == 2 ? StartColumns(rows[0], rows[1]) : nil   // the chip's action and its list
            columns?.narrow = narrow
            show(columns.map { [$0] } ?? rows)
        }
    }
}

extension NSView {
    /// `settle` in the start page this view is a part of: the outermost stack it's in, as a group can stand in a
    /// column.
    func settleInPage(_ change: () -> Void) {
        let stacks = sequence(first: superview) { $0?.superview }.lazy.map { $0 as? NSStackView }.prefix { $0 != nil }
        guard let page = stacks.compactMap(\.self).last else { return change() }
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

/// One choice: a symbol or a logo, a name with a small note after it, and its shortcut at the right. There is no plate:
/// the name is grey and comes up to full ink under the pointer, as in the sidebar, and the one Return starts
/// (`isDefault`) is always in full ink.
@MainActor
final class StartRow: PointerControl {
    /// The column the icons stand in: a logo's side, or a symbol's, which are wider than their size.
    private static let slot = Metrics.iconSlot + Metrics.iconGap
    private let title: String, isDefault: Bool
    private let icon: NSImageView
    private let name: NSTextField
    private let note = NSTextField(labelWithString: "")
    private var badge: NewGroupBadge?
    /// What a click and a ⌘-click do, for the tooltip.
    private var actions: String?

    convenience init(_ a: NewTabChoices.Action) {
        // Asked for at the size the row gives a symbol: a glyph keeps the size it's made at, so at the default Kelp's
        // own stood smaller than the symbols around them.
        self.init(
            image: .symbol(a.symbol, size: Metrics.iconLarge), title: a.title, shortcut: a.key.map(KeyBindings.display),
            action: a.run)
        toolTip = a.help
    }

    init(
        image: NSImage?, title: String, detail: String? = nil, shortcut: String? = nil, isDefault: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isDefault = isDefault
        icon = NSImageView(image: image ?? NSImage())
        name = .label(title, font: .ui(TextSize.body), color: .secondaryLabelColor)
        super.init(frame: .zero)
        onClick = action
        layer?.cornerRadius = Metrics.radiusSM   // the keyboard focus ring's
        icon.symbolConfiguration = .chrome(Metrics.iconLarge)
        note.font = .uiDigits(TextSize.caption)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.init(240), for: .horizontal)   // the name wins
        note.stringValue = detail ?? ""
        note.isHidden = detail == nil
        let key = NSTextField.keyHint(shortcut ?? "")
        key.isHidden = shortcut == nil
        let row = NSStackView(views: [icon, name, note, NSView(), key])
        row.spacing = Metrics.gapWide
        row.detachesHiddenViews = true
        pin(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: TextSize.of(Metrics.rowSection)),
            icon.widthAnchor.constraint(equalToConstant: Self.slot)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        refreshPointer()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func showPointer(hovering: Bool, pressed: Bool) {
        let ink: NSColor = isDefault || hovering || pressed ? .labelColor : .secondaryLabelColor
        name.textColor = ink
        icon.contentTintColor = ink   // symbols only; real icons keep their colors
        badge?.pointed = hovering
    }

    /// With ⌘ held over an agent's row, a click starts it in a new group: the new-group badge fades into the logo's
    /// corner. The tooltip and VoiceOver say both all the time.
    func offerNewGroup() {
        let badge = NewGroupBadge(size: Metrics.iconTiny)
        badge.pin(to: icon, side: Metrics.appIcon, in: self)
        self.badge = badge
        actions = String(localized: "New \(title)") + "\n" + String(localized: "⌘-click: in a new group")
        toolTip = actions
        setAccessibilityHelp(actions)
    }

    /// Says after the name how full the agent's plan is, or nothing for a plan that is unused or not read.
    func show(_ plan: AgentNote?) {
        if window != nil, note.stringValue != plan?.amount ?? "" { note.crossfade() }   // one read late fades in
        note.stringValue = plan?.amount ?? ""
        note.textColor = plan?.color ?? .secondaryLabelColor
        note.isHidden = plan == nil
        note.setContentCompressionResistancePriority(.required, for: .horizontal)
        toolTip = [actions, plan?.tip].compactMap { $0 }.joined(separator: "\n")
        setAccessibilityLabel([title, plan?.text].compactMap { $0 }.joined(separator: ", "))
    }
}

/// The project's group templates (`LayoutTemplates`), shown first on an empty screen: the ones saved here, then the
/// .kelp.yaml's templates once that file is read (and trusted). A click arranges this screen as the template says; the
/// list is hidden while there are none. A saved template's menu deletes it; a template from the file is changed in the
/// file.
@MainActor
final class TemplateGroup: StartGroup {
    private let store: LayoutTemplates, workspace: Worktree

    init(app: AppModel, workspace worktree: Worktree) {
        store = LayoutTemplates(app: app)
        workspace = worktree
        super.init(String(localized: "Templates"))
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
            let row = StartRow(image: .symbol("rectangle.split.2x1"), title: t.name, detail: store.summary(t)) {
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
        show(rows)
    }
}

extension NSMenu {
    /// The "N More" row's menu: each agent, with its ⌘ stand-in "… in New Group" (a click on it is a ⌘-click, which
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
        none.font = .ui(TextSize.body)
        none.textColor = .secondaryLabelColor
        var rows: [NSView] = [none]
        rows += app.catalog.suggested.map { agent in
            StartRow(
                image: app.catalog.icon(agent.id, size: StartView.logo), title: agent.name,
                detail: app.catalog.about(agent.id)
            ) {
                onInstall(agent)
            }
        }
        // Installing, updating and setting up agents is the catalog's (Settings), not something the "+" menu starts.
        rows.append(
            StartRow(image: .symbol("square.grid.2x2"), title: String(localized: "Agent Catalog…")) {
                SettingsWindow.show(app, section: "catalog")
            })
        return rows
    }
}
