// Builds the sidebar's tree from the model: nodes made from projects, workspaces and sessions, and how the tree is
// refreshed, selected and folded.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI
import WorkbenchKit

extension SidebarController {
    // MARK: model → tree

    private func build() -> [Node] {
        // With profiles, the projects of the one shown. Narrowed to one (the bar over the list), that project alone.
        // The chats outside every project are Chats' own list (`buildChats`).
        if holdsChats { return buildChats() }
        let screens = app.workbench.screenRows.map { Node(.screen($0)) }
        let projects = app.arrangement.shownProjects.filter { !NoProject.holds($0) }
        let scope = self.scope
        var tree = SidebarTree(
            projects: projects, workspaces: projects.flatMap { app.workspaces(of: $0) },
            sessions: app.workbench.shownSessions)
        tree.activeFirst = app.settings[SettingKeys.sidebarOrder] == "active"
        tree.parked = app.arrangement.parkedIds
        let servers = app.extensions.all.servers
        tree.hosts = Dictionary(
            projects.compactMap { project in
                servers == nil ? nil : RemoteHost.of(project.path).map { (project.id, $0.host) }
            }
        ) { first, _ in
            first
        }
        servers?.listed(Set(tree.hosts.values))
        projectHosts = tree.hosts
        leavePage(unless: Set(tree.hosts.values))
        tree.folded = Set(collapsed.filter { $0.hasPrefix("h:") }.map { String($0.dropFirst(2)) })
        tree.foldedProjects = Set(collapsed.filter { $0.hasPrefix("p:") }.map { String($0.dropFirst(2)) })
        tree.withTabs = Self.madeWithTabs(app)
        tree.openFiles = Self.openFiles(app)
        tree.openPages = Self.openPages(app)
        tree.recent = recentProjects
        tree.olderOpen = olderOpen
        let node = Self.node
        // Every project is built, for the bar to know which have something in them; the list may show one.
        let built = tree.build()
        busyProjects = Set(
            built.compactMap { item in
                guard case .project(let id) = item.kind, !item.children.isEmpty || !item.hidden.isEmpty else {
                    return nil
                }
                return id
            })
        guard let scope else { return screens + built.map(node) }
        tree.recent = nil
        tree.projects = projects.filter { $0.id == scope }
        return screens + tree.build().filter { if case .parked = $0.kind { false } else { true } }.map(node)
    }

    /// The row a tree item makes, with rows for what's under it.
    static func node(_ item: SidebarItem) -> Node {
        let built = Node(item.kind)
        built.children = item.children.map(node)
        built.workspace = item.workspace
        built.under = item.under
        built.branch = item.branch
        built.hidden = item.hidden
        built.older = item.older
        return built
    }

    /// The ways to add a project, as the File menu shows them: a folder (new or existing), a clone, a project over SSH.
    @objc func addMenu(_ button: NSButton) {
        let menu = NSMenu(), app = app
        for id in ["workspace.addProject", "workspace.cloneRepository", "workspace.addRemote"] {
            guard let command = app.extensions.command(id) else { continue }
            app.extensions.showKey(id, on: menu.add(command.title) { app.extensions.run(id) })
        }
        button.popUpMenuBelow(menu)
    }

    /// Same shape → refresh the visible cells; new shape → the rows that come or go do (`merge`), and the others keep
    /// their views, expansion and selection. Rows that come or go fade and the rest make room, unless the change isn't
    /// `moving` (the whole list slides to another profile).
    func refresh(moving: Bool = true) {
        let next = build()
        // A project's row also stands for its one workspace. When that workspace arrives after the project (or
        // changes), the nodes must be new. Otherwise `workspaceNode` doesn't find the row for the workspace on screen,
        // and nothing is selected.
        func flat(_ ns: [Node]) -> [String] {
            ns.flatMap { node -> [String] in
                let marks = [
                    node.workspace.map { "=" + $0 }, node.under.map { "<" + $0 }, node.branch.map { "^" + $0 }
                ]
                let shape =
                    node.key + marks.compactMap { $0 }.joined() + (node.hidden + node.older).map { "~" + $0 }.joined()
                return [shape] + flat(node.children)
            }
        }
        let nextShape = flat(next)
        projectsBar.reload()
        if nextShape == shape {
            updateVisibleCells()
            return
        }
        let before = shownRows(), places = rowPlaces(), cardFrames = cards.mapValues(\.frame)
        if moving { leaveGhosts(of: before, next: next) }
        let anew = shape.isEmpty || !moving   // the first time, in another ink, or for another profile
        shape = nextShape
        syncing = true
        instantly {
            if anew {
                roots = next
                outline.reloadData()
            }
            // In one batch: opened one by one, each row made the rows after it, and the next one pushed them out again.
            outline.beginUpdates()
            if !anew { merge(next) }
            openRows()
            outline.endUpdates()
        }
        syncing = false
        outline.kept = outline.kept.filter { index.byKey[$0.key] === $0.value.node }   // a row's cell goes with it
        // As with the cells, a row's height was taken before the rows under it opened, as the end of its card.
        rowHeights = (0..<outline.numberOfRows).map { outline.rect(ofRow: $0).height }
        // The cells were made before their rows expanded. The cards go where the rows are now.
        instantly { updateVisibleCells() }
        if !anew {   // rows moved under a pointer that stood still
            outline.enumerateAvailableRowViews { view, _ in (view as? SidebarRowView)?.recheckPointer() }
        }
        syncSelection()
        guard moving else { return }
        settle(from: before)
        closeUp(after: before, rows: places, cards: cardFrames)
    }

    /// Selects the row of what's on screen: the agent whose tab has focus, or else its workspace. When several rows are
    /// selected, they stay selected.
    func syncSelection() {
        if let page = app.workbench.page { return select(page: page) }
        guard let id = app.workbench.workspaceId, outline.selectedRowIndexes.count <= 1 else { return }
        // A workspace of the other list (the projects', Chats') leaves nothing picked in this one.
        guard let workspace = workspaceNode(id) else { return deselect() }
        // When you reach a chat from elsewhere (⌃1, the line above the list) while its project folds it away, the
        // project opens. A folded project's screens keep their rows, so reaching a screen leaves it folded. This
        // happens only on the way in, so a project you fold while you're in it stays folded.
        let tab = app.workbench.focusedTab ?? ""
        let chat = TabURI.scheme(tab) == "session" ? TabURI.body(tab) : nil
        if id != revealed, let chat,
            let project = Self.isHeader(workspace) ? workspace : outline.parent(forItem: workspace) as? Node,
            isCollapsed(project), index.holding[chat] != nil
        {
            revealed = id
            unfold(project)
            return syncSelection()   // the rows were made again
        }
        revealed = id
        // A child agent has no row, so its parent's row stands for it.
        let on = TabURI.body(tab), parent = app.session(on)?.parent ?? ""
        let agent =
            TabURI.scheme(tab) == "session"
            ? workspace.children.first { $0.kind == .agent(on) || $0.kind == .agent(parent) } : nil
        let row =
            agent.map { outline.row(forItem: $0) }.flatMap { $0 >= 0 ? $0 : nil }
            ?? (TabURI.scheme(tab) == "file" ? row("f:" + id + "|" + tab, under: "o:" + id) : nil)
            ?? row("t:" + id + "|" + (app.workbench.focusedTabId ?? ""), under: "b:" + id)
            ?? outline.row(forItem: workspace)
        guard row >= 0 else { return }
        if outline.selectedRow != row {
            syncing = true
            outline.selectRowIndexes([row], byExtendingSelection: false)
            syncing = false
        }
        keepOpenInView()
    }

    private func deselect() {
        guard !outline.selectedRowIndexes.isEmpty else { return }
        syncing = true
        outline.deselectAll(nil)
        syncing = false
    }

    /// The row of an open file or page: its own row, or the row `fold` that folds it away. nil when it has neither.
    private func row(_ key: String, under fold: String) -> Int? {
        guard let item = node(key), let fold = node(fold) else { return nil }
        let own = outline.row(forItem: item)
        let row = own >= 0 && !isCollapsed(fold) ? own : outline.row(forItem: fold)
        return row >= 0 ? row : nil
    }

    /// Closes a server's page when its last project goes, and goes back to the workspace behind it. This Mac's stays.
    private func leavePage(unless hosts: Set<String>) {
        guard let page = app.workbench.page, TabURI.scheme(page) == "host", !TabURI.body(page).isEmpty,
            !hosts.contains(TabURI.body(page)),
            let id = app.workbench.workspaceId ?? app.openWorkspaces.first?.id
        else { return }
        app.workbench.show(workspace: id, comes: false)
    }

    /// Selects the row of the page on screen: a server's header, or a screen's own row. It is in one list only, so the
    /// other (the projects', Chats') picks nothing.
    private func select(page: String) {
        let key = TabURI.scheme(page) == "host" ? "h:" + TabURI.body(page) : "s:" + page
        guard let item = node(key) else { return deselect() }
        let row = outline.row(forItem: item)
        guard row >= 0, outline.selectedRow != row else { return }
        syncing = true
        outline.selectRowIndexes([row], byExtendingSelection: false)
        syncing = false
    }

    /// Lights the rows of these chats as if the pointer were on them. A chat in a folded project or group lights that
    /// project's or group's row.
    func light(sessions ids: Set<String>) {
        chats?.light(sessions: ids)
        var rows = IndexSet()
        for id in ids { if let row = shownRow("a:" + id) { rows.insert(row) } }
        outline.enumerateAvailableRowViews { view, row in (view as? SidebarRowView)?.lit = rows.contains(row) }
    }

    /// The row a node shows in: its own row, the nearest folded row above it, or the row of a folded project that
    /// holds it as a logo.
    func shownRow(_ key: String) -> Int? {
        if key.hasPrefix("a:"), case let id = String(key.dropFirst(2)), let holder = index.holding[id] {
            let row = outline.row(forItem: holder)
            if row >= 0 { return row }
        }
        func path(_ nodes: [Node]) -> [Node]? {
            for node in nodes {
                if node.key == key { return [node] }
                if let below = path(node.children) { return [node] + below }
            }
            return nil
        }
        return path(roots)?.reversed().lazy.map { self.outline.row(forItem: $0) }.first { $0 >= 0 }
    }

    /// Makes the built-ins' sidebar blocks as the registry has them now. Each block is made afresh, in the registry's
    /// order, with the foot blocks last.
    func makeSections() {
        guard let sections else { return }
        sections.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let all = app.extensions.all.sidebarSections
        // Machines goes on from Chats, both being places to open. The profiles and the plan limits are each set off by
        // a line.
        let places = all.filter { !$0.foot }.map { $0.make() }, feet = all.filter(\.foot).map { $0.make() }
        let blocks = places + [profileRow] + feet
        (sections as? SidebarFoot)?.lined = [profileRow] + feet
        for block in blocks {
            sections.addArrangedSubview(block)
            block.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
        }
    }

    /// Keeps the workspace on screen in view, with its agents under it (they can show up after it was selected).
    func keepOpenInView() {
        guard let id = app.workbench.workspaceId, let workspace = workspaceNode(id) else { return }
        let row = outline.row(forItem: workspace)
        guard row >= 0 else { return }
        if let last = workspace.children.last, outline.isItemExpanded(workspace) {
            outline.scrollRowToVisible(outline.row(forItem: last))
        }
        outline.scrollRowToVisible(row)
    }
    func isCollapsed(_ node: Node) -> Bool {
        if Self.isHeader(node) { return collapsed.contains(node.key) }
        return !node.children.isEmpty && (!outline.isItemExpanded(node) || folding[node.key] != nil)
    }
}

/// Folding the projects together.
extension SidebarController {
    /// ⌥-click on a project's arrow: every project folds or opens as this one does, as a folder's arrow in Finder.
    func foldAllProjects(like node: Node) { fold(projects, !collapsed.contains(node.key)) }

    /// Collapse Other Projects: every project but `key` folds, and `key` stays as it is.
    func foldProjects(except key: String) { fold(projects.filter { $0 != key }, true) }

    /// The fold keys of the projects in the list.
    private var projects: [String] { index.byKey.keys.filter { $0.hasPrefix("p:") } }

    /// Folds or opens the projects `keys` together, as one change however many there are (`foldProject`).
    private func fold(_ keys: [String], _ folded: Bool) {
        var now = collapsed
        if folded { now.formUnion(keys) } else { now.subtract(keys) }
        guard now != collapsed else { return }
        collapsed = now
        foldingHost = true
        refresh()
        foldingHost = false
        keys.forEach(refreshCell)
    }
}
