// The sidebar's outline view: its data source and delegate, row heights and gaps, finding nodes, and the selection.
import AppKit
import Core
import DesignKit
import SwiftUI
import WorkbenchKit

extension SidebarController {
    // MARK: data source / delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Node)?.children.count ?? roots.count
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Node)?.children[index] ?? roots[index]
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? Node)?.children.isEmpty ?? true)
    }
    static func isHeader(_ item: Any?) -> Bool {
        if case .project? = (item as? Node)?.kind { true } else { false }
    }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        switch (item as? Node)?.kind {
        case .parked?, .files?, .pages?, .older?:
            return false   // a click on a row that folds folds or opens it (`clicked`)
        default: break
        }
        return !Self.isHeader(item) || (item as? Node)?.workspace != nil
    }
    // Every item has an outline cell, projects too, because the outline doesn't fold an item without one. The triangle
    // isn't drawn (SidebarOutline), since the rows have their own chevron.
    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { true }
    // One line per row, as tall as Finder's rows at the same sidebar size. An agent that asks gets a second line.
    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let node = item as? Node else { return TextSize.of(rowBase) }
        if underFold(node) { return 0.01 }   // the outline doesn't accept 0
        let pad = pads(node)
        // The edge of the row's card keeps its room, because without it the cell's height comes out below 0, and the
        // outline throws on that.
        return rest(node) + pad.top + pad.bottom
    }
    /// A row's own height, without the room its card's ends take: one line, two for an agent that asks, less for this
    /// Mac's heading (its name hangs from the row's top, as the list's own inset gives the room over it), and next to
    /// nothing for a row that is arriving or under a fold. Its pill and its name stand in this, hung from the card's
    /// top. It is asked of the row itself: a list of heights by row number names another row once a project above
    /// folds, and the name then stood 6 pt off its pill.
    func rest(_ node: Node) -> CGFloat {
        if underFold(node) || arriving.contains(node.key) { return 0.01 }
        if case .host("") = node.kind { return TextSize.of(rowBase / 2 + 8) }
        return TextSize.of(rowBase + (hasAsk(node) ? 16 : 0))
    }
    /// The row height from Settings › Appearance › Row height. Match System reads macOS's Sidebar icon size (small,
    /// medium, large), as Finder and Mail do. Limit: only the height follows it, and the text stays 13 pt (Text size
    /// scales that).
    var rowBase: CGFloat {
        if let passRowBase { return passRowBase }
        return switch app.settings[SettingKeys.rowHeight] {
        case "compact": Metrics.row
        case "regular": Metrics.rowSection
        case "large": Metrics.rowMenu
        default:
            [1: Metrics.row, 3: Metrics.rowMenu][UserDefaults.standard.integer(forKey: "NSTableViewDefaultSizeMode")]
                ?? Metrics.rowSection
        }
    }

    private func hasAsk(_ node: Node) -> Bool {
        guard case .agent(let id) = node.kind, let session = app.session(id) else { return false }
        return session.rowLine(
            mode: app.settings[SettingKeys.agentDetail], children: app.children(of: id),
            back: app.arrangement.parkedBack[id], plans: app.extensions.all.plans) != nil
    }
    /// The room in a row above a project and below its last row. On cards (the Filled Card look) it is where a card
    /// opens and closes, half the step to the next card outside it, so cards stand one step apart. Off them, an open
    /// project stands a step from the projects round it, and folded ones follow each other with none. A machine's
    /// heading after the first has the line between machines in the room over it (`SidebarRowView.rule`).
    func pads(_ node: Node) -> (top: CGFloat, bottom: CGFloat) {
        let root = root(of: node), pad = SidebarRowView.pad
        let index = roots.firstIndex { $0 === root } ?? 0
        // Under Add Project's row the list's own inset is room enough.
        let over = app.settings[SettingKeys.projectsBar] ? Metrics.gap : 0
        if case .screen = root.kind { return (index == 0 ? over : 0, 0) }
        if case .host = root.kind {
            return (index == 0 ? 0 : ruled(root) ? SidebarRowView.ruled : Metrics.gap, 0)   // index 0: the list's inset
        }
        if holdsChats, cardInset(root) == nil {   // as much over the first row as under the last
            return (index == 0 && node === root ? Metrics.gapTight : 0, node === lastRow(root) ? Metrics.gapTight : 0)
        }
        if cardInset(root) == nil, case .project = root.kind {
            let opens = { (root: Node) in self.lastRow(root) !== root }
            let gap = index == 0 ? over : opens(root) || opens(roots[index - 1]) ? SidebarRowView.step : 0
            let top = node === root ? gap : 0
            guard node === lastRow(root) else { return (top, 0) }
            return (top, index == roots.count - 1 ? SidebarRowView.step : 0)
        }
        let top = node === root ? pad : 0
        return (top, node === lastRow(root) ? pad : 0)
    }
    /// How far in from the sides the card under the row is (SidebarRowView.band), or nil when the row has none. A
    /// project has a card only in the Filled Card look.
    func cardInset(_ node: Node) -> CGFloat? {
        guard case .project = root(of: node).kind, projectCards else { return nil }
        return SidebarRowView.cardBand
    }
    /// Whether the row is a machine's heading under another machine's rows, so a line stands over it.
    func ruled(_ node: Node) -> Bool {
        guard case .host = node.kind else { return false }
        return roots.first { if case .screen = $0.kind { false } else { true } } !== node
    }
    /// Whether every project is on a card of its own (the Filled Card look).
    var projectCards: Bool { app.arrangement.projectLook.style == .card }
    func root(of node: Node) -> Node {
        var top = node
        while let up = outline.parent(forItem: top) as? Node { top = up }
        return top
    }
    /// The last row under `node`, or `node` itself when it is folded or folding.
    func lastRow(_ node: Node) -> Node {
        var last = node
        while outline.isItemExpanded(last), folding[last.key] == nil, let child = last.children.last { last = child }
        return last
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { SidebarRowView() }
    /// Typing a name jumps to its row (the cells have no textField the outline could read it from).
    func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tc: NSTableColumn?, item: Any) -> String? {
        switch (item as? Node)?.kind {
        case .project(let id)?: app.projectName(id)
        case .workspace(let id)?: app.worktree(id)?.displayName
        case .agent(let id)?: app.session(id).map(app.catalog.displayName)
        case .host(let host)?: host.isEmpty ? String(localized: "This Mac") : host
        case .parked?: String(localized: "Parked")
        case .file(_, let uri)?: SidebarCell.fileName(uri)
        case .page(let id, let tab)?: SidebarCell.pageTitle(tab, on: id, app)
        case .screen(let uri)?: app.extensions.ownScreen(uri)?.title
        default: nil
        }
    }
    func outlineView(_ outlineView: NSOutlineView, didAdd rowView: NSTableRowView, forRow row: Int) {
        place(rowView, row)
    }

    func place(_ rowView: NSTableRowView, _ row: Int) {
        guard let rowView = rowView as? SidebarRowView else { return }
        let node = outline.item(atRow: row) as? Node
        rowView.pads = node.map(pads) ?? (0, 0)
        rowView.cardInset = node.flatMap(cardInset)
        rowView.rule = node.map(ruled) ?? false
        rowView.content = node.map(rest) ?? 0
        rowView.takesGift = agent(atRow: row).map(app.workbench.takers.contains) ?? false
        if chatDrag != nil { dim(rowView, row) }
        // A machine's heading and a project's row never close up, but for a project under a fold. This Mac's name
        // stands so near the top that the "+" under the pointer reaches past it, and a project's colour glows past its
        // row.
        guard let node, outline.parent(forItem: node) == nil else { return }
        switch node.kind {
        case .host, .project: rowView.clipsToBounds = arriving.contains(node.key)
        default: break
        }
    }
    /// The cards follow rows that open, close or move, and a project's last row changes height with them. Inside an
    /// animation group, the cards move with the group. Outside one, they move the way the outline moves rows by itself
    /// (in a quarter second).
    func outlineView(_ outlineView: NSOutlineView, viewFor tc: NSTableColumn?, item: Any) -> NSView? {
        let made = (item as? Node).flatMap(cell)
        cutNames(of: made)
        return made
    }
    private func cell(for node: Node) -> NSView? {
        if case .parked = node.kind { return parkedHeader(count: node.children.count) }
        if case .host(let host) = node.kind {
            let header = app.extensions.all.servers?.header(host, serverRow(host))
            header?.update()
            return header
        }
        // A row scrolled back into the list gets the cell it had: making one is most of what a scroll step costs.
        // Its icon may have glowed when the pointer left it out of the list, so it is told whether it glows.
        if let kept = outline.kept[node.key], kept.node === node {
            kept.update()
            kept.glowIcon(glowing == node.key)
            return kept
        }
        let cell = SidebarCell(node: node, owner: self)
        outline.kept[node.key] = cell
        cell.update()
        return cell
    }

    func outlineViewItemDidCollapse(_ notification: Notification) { remember(notification, collapsed: true) }
    func outlineViewItemDidExpand(_ notification: Notification) { remember(notification, collapsed: false) }
    /// A project folds in the tree, not in the outline (`foldProject`), so ← on its row folds it that way.
    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
        guard !syncing, Self.isHeader(item), let node = item as? Node else { return true }
        if !collapsed.contains(node.key) { foldProject(node.key) }
        return false
    }
    private func remember(_ notification: Notification, collapsed didCollapse: Bool) {
        if !syncing, let node = notification.userInfo?["NSObject"] as? Node, node.foldsTabs {
            if didCollapse { filesOpen.remove(node.key) } else { filesOpen.insert(node.key) }
            refreshCell(node.key)   // its chevron turns
            syncSelection()   // the line goes to the file in front, or back to the row that holds it
            return instantly { updateCard() }
        }
        guard !syncing, let node = notification.userInfo?["NSObject"] as? Node, node.id != nil, !Self.isHeader(node)
        else { return }
        // When a project folds, its workspaces fold with it. That isn't the user folding them, so it isn't saved.
        if let parent = outline.parent(forItem: node) as? Node, !outline.isItemExpanded(parent) { return }
        if didCollapse { collapsed.insert(node.key) } else { collapsed.remove(node.key) }
        if !didCollapse, case .project = node.kind {
            syncing = true
            expand(node)
            syncing = false
        }
        refreshCell(node.key)   // a collapsed row shows its agents' state itself
        instantly { updateCard() }   // the card ends at another row; rows are in place (toggle moved them first)
    }
}

/// Finding rows.
extension SidebarController {
    /// Returns the row for a workspace: its own row, or the project's row when the project stands for it (a project
    /// with one screen, or a folded one).
    func workspaceNode(_ id: String) -> Node? { index.byKey["w:" + id] ?? index.standingFor[id] }

    func node(_ key: String) -> Node? { index.byKey[key] }

    /// Each row by its key, the first row (top to bottom) that stands for a project's own screen, and the folded row
    /// that holds a chat as a logo. The first one seen wins, as a walk from the top would find it.
    struct NodeIndex {
        var byKey: [String: Node] = [:], standingFor: [String: Node] = [:], holding: [String: Node] = [:]
        init(_ roots: [Node]) {
            func add(_ nodes: [Node]) {
                for node in nodes {
                    if byKey[node.key] == nil { byKey[node.key] = node }
                    if let own = node.workspace, standingFor[own] == nil { standingFor[own] = node }
                    for chat in node.hidden where holding[chat] == nil { holding[chat] = node }
                    add(node.children)
                }
            }
            add(roots)
        }
    }
}

/// Selecting a row opens what it stands for.
extension SidebarController {
    func outlineViewSelectionDidChange(_ notification: Notification) {
        card.close()
        locateCurrent()
        // With several rows selected nothing opens, because they wait for the menu.
        guard !syncing, outline.selectedRowIndexes.count == 1,
            let node = outline.item(atRow: outline.selectedRow) as? Node
        else { return }
        open(row: node)
    }

    /// Opens what a row stands for. It has the window to itself, also when a page stood beside the chats. ⌥-click
    /// (`option`) puts it beside the page that is in sight. ⌘ and ⇧ stay for picking several rows.
    func open(row node: Node, option: Bool = NSApp.currentEvent?.isClick(with: .option) == true) {
        let bench = app.workbench, besidePage = option && bench.inPlace
        func comes(unless away: Bool) { if !away { bench.see(besidePage ? .both : .chats) } }
        switch node.kind {
        case .workspace(let id):
            revealed = id   // a screen picked from a folded project leaves the project folded
            comes(unless: bench.inOwnWindow(id))
            app.workbench.show(workspace: id)
        case .agent(let id):
            let group = app.session(id)?.worktreeId
            // With no page there, ⌥-click is another action of the same row: the chat's group goes into a window of its
            // own (as its row's Open in Own Window).
            if option, !besidePage, let group, !bench.inOwnWindow(group) { bench.moveToOwnWindow(group) }
            comes(unless: bench.inOwnWindow(group))
            app.workbench.focus(session: id)
            app.arrangement.parkedBack[id] = nil   // once opened, its "Back:" line has been read
        case .project:
            guard let id = node.workspace else { break }
            // When the project's screen is already showing, the pill stays with the tab.
            revealed = id
            comes(unless: bench.inOwnWindow(id))
            if id == app.workbench.workspaceId, app.workbench.page == nil, !app.workbench.placeInFront {
                syncSelection()
            } else {
                app.workbench.show(workspace: id)
            }
        case .host(let host):
            comes(unless: bench.pageWindows[TabURI.server(host)] != nil)
            app.workbench.openServer(host)
        case .screen(let uri):
            comes(unless: bench.pageWindows[uri] != nil)
            app.workbench.show(page: uri)
        case .file(let id, let uri):
            comes(unless: bench.inOwnWindow(id))
            app.workbench.open(uri, workspace: id)
        case .page(let id, let tab): app.workbench.showPage(tab, workspace: id)
        case .parked, .files, .pages, .older: break
        }
    }
}
