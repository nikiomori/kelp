import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI

/// The right side of the window: a row of panel icons (from extensions) above the selected panel. The row is a scope
/// bar like Mail's and Finder's: plain icons, with the selected icon on the same grey as a chosen row, in a capsule.
/// The row is the first line of the panel's card (level with the tabs, under the panel's name), or its last.
/// Icons can be dragged into order, and a right-click on the row hides icons and moves the row.
/// Icons that don't fit go into a » menu, as a toolbar's do. In a column at the window's edge the icons can stand
/// alone, with the panel closed.
@MainActor
final class InspectorController: NSViewController {
    let app: AppModel
    init(app: AppModel) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    let selector = CapsuleStack(), sites = SiteColumn(), room = SiteRoom()
    /// The view the row's constraints place: the row itself, bare on the window's grey.
    private var bar: NSView { selector }
    var buttons: [NSButton] = []
    var counts: [CountBadge] = []   // one per button
    let more = PanelIcon("chevron.right.2", String(localized: "More Panels"))
    let moreBadge = CountBadge()
    /// The panels whose icons went into the » menu for lack of room (not those hidden through the row's menu).
    var folded: [Int] = []
    /// For each panel, the key of the dot it had when the user saw the panel. The dot stays off until that key changes.
    var seen: [String: String] = [:]
    private var polls: [Task<Void, Never>] = []
    let host = NSView()   // clips the panel (see showSelected)
    /// What holds the shown panel, for the picture of it a switch leaves (`MainWindowController.showWorkspace`).
    var panel: NSView { host }
    var panels: [PanelSpec] = []
    private var made: [String: NSViewController] = [:]
    /// True from ⌥⌘1–9 until the shown panel's list has taken the keys.
    private var takesKeys = false
    /// One constraint for each choice of Settings › Appearance › Inspector icons (left, centered, right); the active
    /// one holds the row in place.
    private var align: [String: NSLayoutConstraint] = [:]
    /// The constraints for each choice of Settings › Appearance › Inspector icons position: the row level with the
    /// tabs, a bar under the panel, or a column down the inspector's right edge (which has room for every icon).
    private var top: [NSLayoutConstraint] = [], bottom: [NSLayoutConstraint] = [], side: [NSLayoutConstraint] = []
    private lazy var columnEdge = bar.trailingAnchor.constraint(equalTo: view.trailingAnchor)   // one of `side`
    private let rowSep = NSBox()   // the line over the bar at the bottom
    /// The panel's name in the inspector's top band, level with the traffic lights, because the icons alone don't say
    /// which panel is open.
    private let panelTitle = NSTextField(labelWithString: "")
    private let empty = EmptyStateView()
    let card = SidebarCard()
    private var hostLeading: NSLayoutConstraint?
    /// The panel's edge beside a column of icons, or over a page that page's own.
    private lazy var hostEnd = host.trailingAnchor.constraint(equalTo: bar.leadingAnchor)
    private lazy var hostWide = host.widthAnchor.constraint(equalToConstant: 0)
    private lazy var narrowest = view.widthAnchor.constraint(greaterThanOrEqualToConstant: Metrics.inspectorNarrowest)
    /// Whether only the icons show (`Workbench.iconsAlone`). The panel keeps its width out of sight, so nothing in it
    /// is laid out anew.
    var isClosed = false {
        didSet {
            guard isClosed != oldValue else { return }
            hostWide.constant = host.frame.width
            NSLayoutConstraint.deactivate(isClosed ? [hostLeading, narrowest].compactMap(\.self) : [hostWide])
            NSLayoutConstraint.activate(isClosed ? [hostWide] : [hostLeading, narrowest].compactMap(\.self))
            showSelected()
        }
    }
    /// Whether the panel lies over a page (`PanelOver`): it shows all the same, on a ground of its own, and the band
    /// over it is the page's.
    var isOver = false {
        didSet {
            card.isOver = isOver
            hostEnd.constant = isOver ? -Card.gap : 0
            isClosed = !isOver && app.workbench.iconsAlone
            showSelected()
        }
    }
    /// The panel chosen last. Before that, the first one of the project's: the web pages' tabs open when asked for.
    var shown: PanelSpec? {
        panels.first { $0.id == app.workbench.inspectorPanel } ?? panels.first { $0.role != .pages } ?? panels.first
    }
    /// Room on the left that belongs to the inspector itself: the floating inspector's margin inside its border, as
    /// the sidebar has on its right (`SidebarController.gutter`), or 0 when docked, where the editor card's gap is it.
    var gutter: CGFloat {
        get { hostLeading?.constant ?? 0 }
        set { hostLeading?.constant = newValue }
    }

    /// The icon row asks for no width of the inspector: less than what holds a split's side at its width.
    private static let yields: Float = 200

    override func loadView() {
        let root = InspectorView()
        let hostLeading = host.leadingAnchor.constraint(equalTo: root.leadingAnchor)
        self.hostLeading = hostLeading
        root.rowMenu = { [weak self] in self?.rowMenu($0) }
        let pad = Metrics.iconGap
        selector.spacing = pad
        selector.edgeInsets = NSEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
        more.target = self
        more.action = #selector(showMore(_:))
        more.rested = { [weak self] in self?.showMore(byHover: true) }
        more.setButtonType(.momentaryChange)
        Self.size(more)
        pin(moreBadge, on: more)
        panelTitle.lineBreakMode = .byTruncatingTail
        panelTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        host.clipsToBounds = true
        let sep = NSBox()
        sep.boxType = .separator
        rowSep.boxType = .separator
        // The panel sits on a card like the sidebar's, set in from the window's edges.
        for part in [card, bar, sep, rowSep, panelTitle] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(part)
        }
        host.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(host)
        track(owner: self) { [app] in
            app.themes.look
        } changed: { [card] look in
            card.look = look
        }
        // Like the sidebar, the inspector runs the window's full height. Its top band, as tall as the title bar, holds
        // the panel's name and, in the corner, the window's inspector toggle. The inspector's rows start under the
        // band.
        let under = NSLayoutGuide()
        root.addLayoutGuide(under)
        under.topAnchor.constraint(equalTo: root.topAnchor, constant: WindowBar.height).isActive = true
        align = [
            "left": bar.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Metrics.insetTrailing),
            "center": bar.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            "right": bar.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Metrics.insetTrailing)
        ]
        align.values.forEach { $0.priority = .defaultHigh }
        // The bar is either level with the tabs and as tall as their strip, or just as tall and under the panel.
        let band = [
            bar.centerYAnchor.constraint(equalTo: under.topAnchor),
            bar.centerYAnchor.constraint(equalTo: card.bottomAnchor),
            rowSep.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            sep.bottomAnchor.constraint(equalTo: under.topAnchor)
        ]
        // The band is as tall as the tab strips beside it (Settings › Appearance › Tab height).
        track(owner: self) { [app] in
            TabStrip.height(app.settings)
        } changed: { height in
            zip(band, [height / 2, -height / 2, -height, height]).forEach { $0.constant = $1 }
        }
        let across = [
            bar.heightAnchor.constraint(equalToConstant: Metrics.segmentCapsule),
            host.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Card.gap)
        ]
        top =
            across + [
                band[0], card.topAnchor.constraint(equalTo: under.topAnchor),
                card.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                host.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Card.gap),
                host.topAnchor.constraint(equalTo: sep.bottomAnchor)
            ]
        bottom =
            across + [
                band[1], band[2], card.topAnchor.constraint(equalTo: host.topAnchor),
                card.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Card.gap),
                host.bottomAnchor.constraint(equalTo: rowSep.topAnchor),
                host.topAnchor.constraint(equalTo: under.topAnchor)
            ]
        side = [
            // A column of bare icons needs no capsule's room round them: an icon's own width parts it from the card.
            bar.widthAnchor.constraint(equalToConstant: Metrics.segment.width),
            bar.topAnchor.constraint(equalTo: under.topAnchor, constant: Metrics.insetTrailing),
            hostEnd,
            host.topAnchor.constraint(equalTo: under.topAnchor),
            host.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -Card.gap),
            card.topAnchor.constraint(equalTo: host.topAnchor), card.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ]
        NSLayoutConstraint.activate([
            // Held to the inspector's width by more, the icons shown were the least it narrowed to, and they fold only
            // once it is narrower.
            bar.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: Metrics.insetTrailing)
                .withPriority(Self.yields),
            bar.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -Metrics.insetTrailing)
                .withPriority(Self.yields),
            panelTitle.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Metrics.inset),
            // The icons alone are narrower than that.
            panelTitle.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -Metrics.toggleRoom)
                .withPriority(NSLayoutConstraint.Priority.defaultHigh.rawValue),
            panelTitle.centerYAnchor.constraint(equalTo: root.topAnchor, constant: WindowBar.height / 2),
            band[3],
            sep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            rowSep.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            rowSep.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            hostLeading,
            card.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        empty.place(in: root, under: sep)
        root.onShow = { [weak self] in self?.showSelected() }
        root.onLayout = { [weak self] in self?.fold() }
        view = root
        narrowest.isActive = true
        side.append(columnEdge)
        addSites(to: root)
        followModel(sep)
    }

    /// Updates the inspector when what it follows changes: the text size, the registry, the workspace on screen, the
    /// shown panel, the badges and where the icons sit. `sep` is the line over the panel, hidden when the icons are at
    /// the bottom.
    private func followModel(_ sep: NSBox) {
        track(owner: self) { [app] in
            app.themes.chromeText
        } changed: { [weak self] _ in
            self?.takeTextSize()
        }
        track(owner: self) { [app] in
            app.extensions.revision
        } changed: { [weak self] _ in
            self?.forgetFolderPanels()
            self?.rebuild()
        }
        track(owner: self) { [app] in
            [app.settings[SettingKeys.panelOrder], app.settings[SettingKeys.hiddenPanels] ?? []]
        } changed: { [weak self] _ in
            self?.rebuild()
        }
        track(owner: self) { [app] in
            [app.settings[SettingKeys.inspectorIconsPosition], app.settings[SettingKeys.inspectorIcons]]
        } changed: { [weak self] in
            self?.place(at: $0[0], align: $0[1], sep)
        }
        track(owner: self) { [app, weak self] in
            Values(app.workbench.inspectorPanel, app.workbench.workspaceId == nil, self?.projectAbout)
        } changed: { [weak self] _ in
            self?.showSelected()
        }
        track(owner: self) { [app] in
            app.extensions.all.panels.map { $0.badge?() }
        } changed: { [weak self] _ in
            self?.showCounts()
        }
    }

    /// Panels and counts are built with the current text size, so they are built again when it changes.
    func takeTextSize() {
        panelTitle.font = .ui(TextSize.body, weight: .semibold)
        columnEdge.constant = -Self.columnEdge
        made.keys.forEach(unmake)
        if !panels.isEmpty { rebuild() }   // none yet as the view loads
    }

    /// Places the icons in a row level with the tabs (`top`), in a row under the panel (`bottom`), or in a column at
    /// the right edge (`side`). A column takes no alignment.
    private func place(at position: String, align side: String, _ sep: NSBox) {
        let column = position == "side"
        NSLayoutConstraint.deactivate(top + bottom + self.side + align.values)
        NSLayoutConstraint.activate(column ? self.side : position == "bottom" ? bottom : top)
        let want = align[side] == nil ? "center" : side
        if !column { align[want]?.isActive = true }
        selector.orientation = column ? .vertical : .horizontal
        counts.forEach { $0.beforeNext?.isActive = !column }
        let pad = Metrics.iconGap
        selector.edgeInsets = NSEdgeInsets(top: pad, left: column ? 0 : pad, bottom: pad, right: column ? 0 : pad)
        // The card's edge parts the panel from the icons, wherever they are, so the lines only hold places.
        rowSep.isHidden = true
        sep.isHidden = true
    }

    private func rebuild() {
        let hidden = Set(app.settings[SettingKeys.hiddenPanels] ?? [])
        panels = PanelSpec.ordered(app)
        let ids = Set(panels.map(\.id))
        made.keys.filter { !ids.contains($0) }.forEach(unmake)
        buttons.forEach { $0.removeFromSuperview() }
        more.removeFromSuperview()
        counts = []
        polls.forEach { $0.cancel() }
        polls = panels.compactMap { p in p.poll.map { f in Task { await f() } } }
        buttons = panels.enumerated().map { index, panel in
            let button = PanelIcon(panel.icon, loc(panel.title))
            button.target = self
            button.action = #selector(selected(_:))
            button.tag = index
            button.isHidden = hidden.contains(panel.id)
            button.moved = { [weak self, weak button] position in
                if let self, let button { self.move(button, to: position) }
            }
            button.dropped = { [weak self] in self?.saveOrder() }
            button.contextMenu = { [weak self] in self?.rowMenu($0) }
            Self.size(button)
            let countBadge = CountBadge()
            pin(countBadge, on: button)
            counts.append(countBadge)
            selector.addArrangedSubview(button)
            // The last icon of a row, and every icon of a column, has the window's edge beside it, not another icon.
            countBadge.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -Metrics.iconGap)
                .isActive = true
            return button
        }
        selector.addArrangedSubview(more)
        bar.isHidden = panels.isEmpty
        folded = []
        fold()
        showCounts()
        showSelected()
    }

    /// Whether there is nothing to show: no panels, or no project for them to show (a blank column looked broken).
    /// Activity isn't a project's panel, but it waits for a project too, since without one nothing is running. The web
    /// pages' tabs are no project's.
    private func showEmpty() {
        let none = !isClosed && !panels.isEmpty && app.workbench.workspaceId == nil && shown?.role != .pages
        (card.isHidden, panelTitle.isHidden) = (isClosed, isClosed || isOver)
        host.isHidden = none || isClosed
        if panels.isEmpty {
            empty.show(
                String(localized: "No Panels"), symbol: "sidebar.right",
                text: String(localized: "Turn on an extension in Settings › Extensions."))
        } else {
            empty.show(
                none ? String(localized: "No Project Open") : nil, symbol: "folder",
                text: String(localized: "A project’s files, changes and runs show here."))
        }
    }

    /// Drops the built panels of folder extensions so they are made again, because a reload may have changed what they
    /// show (an agent edits one, then runs `kelp ext reload`). Built-in panels stay as they are.
    private func forgetFolderPanels() {
        let builtin = Set(app.extensions.extensions.filter(\.builtin).map(\.id))
        for p in panels where !builtin.contains(p.extensionId) { unmake(p.id) }
    }

    /// Takes a built panel out, so it is made again the next time it shows.
    private func unmake(_ id: String) {
        made[id]?.view.removeFromSuperview()
        made[id]?.removeFromParent()
        made[id] = nil
    }

    /// Shows a panel by id (menus and commands use this too). With `keys` its list takes the keys once it is on
    /// screen, as ⌥⌘1–9 ask.
    func show(panel id: String, keys: Bool = false) {
        app.workbench.inspectorPanel = id
        app.workbench.setPanel(open: true)
        if keys { takesKeys = true }   // an inspector that is sliding in gives them on arrival
        showSelected()   // now: a panel left and chosen again in one go is no change to hear of
    }
    override func keyDown(with event: NSEvent) { if !answer(event) { super.keyDown(with: event) } }
    /// Esc, when the list passed it on as the command.
    override func cancelOperation(_ sender: Any?) {
        if isOver { app.workbench.setPanel(open: false) }
        app.workbench.focusTab()
    }
    /// Returns the panel's view controller if it was already built (panels are built when first shown).
    func built(_ id: String) -> NSViewController? { made[id] }

    func showSelected() {
        showEmpty()
        guard let panel = shown else { return host.subviews.forEach { $0.removeFromSuperview() } }
        let chosen = isClosed ? nil : zip(panels, buttons).first { $0.0.id == panel.id }?.1
        buttons.forEach { $0.state = $0 === chosen ? .on : .off }
        selector.chosen = chosen
        let title = [loc(panel.title), projectAbout].compactMap(\.self).joined(separator: " · ")
        if panelTitle.stringValue != title, view.window != nil { panelTitle.crossfade() }   // as the panel
        panelTitle.stringValue = title
        fold()
        showCounts()   // marks the shown panel's dot seen (fold put its icon in the row)
        // A collapsed inspector builds nothing: a panel is made when it shows, so a hidden Source Control runs no git.
        guard !isClosed, view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return }
        let vc = made[panel.id] ?? panel.make()
        if made[panel.id] == nil {
            made[panel.id] = vc
            addChild(vc)
        }
        defer {
            if takesKeys, let list = Self.list(in: vc.view) { view.window?.makeFirstResponder(list) }
            takesKeys = false
        }
        guard vc.view.superview !== host else { return }
        if !host.subviews.isEmpty { host.crossfade() }   // one panel fades into the next
        host.subviews.forEach { $0.removeFromSuperview() }
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(vc.view)
        // The panel follows the inspector's width but can't push it. A panel wider than its minimum is clipped instead
        // of shrinking the editor (extension panels with long lines included). The priority is just under required:
        // at 750, the same as a label's own, a bar that didn't fit widened the whole panel instead of cutting its
        // words, and the ends of the rows were cut off.
        let follow = vc.view.widthAnchor.constraint(equalTo: host.widthAnchor)
        follow.priority = .init(999)
        NSLayoutConstraint.activate([
            vc.view.topAnchor.constraint(equalTo: host.topAnchor),
            vc.view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: host.leadingAnchor), follow
        ])
    }
}
