import AppKit
import Core
import DesignKit
import SwiftUI
import WorkbenchKit

extension SidebarController.Node {
    /// The ids that muting this row mutes. A project's row also mutes the workspace it stands for.
    var muteIds: [String] {
        switch kind {
        case .project(let id): [id] + (workspace.map { [$0] } ?? [])
        case .workspace(let id), .agent(let id): [id]
        case .host, .parked, .files, .file, .pages, .page, .older, .screen: []
        }
    }
}

/// What the sidebar's menus and keys do.
extension SidebarController {
    // MARK: actions

    func newChat(_ repo: String) { app.workbench.newChat(repo: repo) }

    /// Adds the places a chat can move to (`WorkspaceActions.places`), and a new group. A chat on a branch has its own
    /// files, so it stays.
    func moveItems(_ menu: NSMenu, chat sid: String) {
        guard let worktree = movable(sid), let repo = app.repo(worktree.repoId) else { return }
        let actions = WorkspaceActions(app), own = mainWorkspace(of: repo, among: app.openWorkspaces)?.id
        let list = NSMenu()
        list.add(String(localized: "New Group")) { Task { await actions.newGroup(from: [sid]) } }
        for group in actions.places(for: sid) {
            list.add(group.id == own ? String(localized: "Back to Project") : group.displayName) {
                Task { await actions.move([sid], to: group.id) }
            }
        }
        menu.add(String(localized: "Move to"), submenu: list)
    }

    private func movable(_ sid: String) -> Worktree? {
        guard let worktree = app.session(sid).flatMap({ app.worktree($0.worktreeId) }),
            worktree.path == app.repo(worktree.repoId)?.path
        else { return nil }
        return worktree
    }
    func refreshCell(_ key: String) {
        guard let node = node(key) else { return }
        refreshCell(node)
    }
    private func refreshCell(_ node: Node) {
        let row = outline.row(forItem: node)
        if row >= 0 { (outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell)?.update() }
    }

    /// The part of a session that decides its rows (`SidebarTree.build`). It stays the same for all of a session's news
    /// except where the session is, whose child it is, and whether it ended.
    static func place(_ session: Session) -> String {
        let shell = session.isTerminal ? "sh" : ""
        return [
            session.id, session.worktreeId ?? "", session.parent ?? "", shell, session.status == .exited ? "x" : "",
            session.branchFolder ?? ""
        ]
        .joined(separator: "|")
    }

    /// Called when sessions changed without any row moving. Only the rows showing those sessions are updated, not every
    /// row in the list: an agent's own row, its parent's row, and the rows above it, since the workspace and project
    /// sum up their agents.
    func sessionsChanged(_ now: [Session]) {
        let changed = now.filter { shownBefore[$0.id] != $0 }
        shownBefore = Dictionary(now.map { ($0.id, $0) }) { _, last in last }
        guard !changed.isEmpty else { return }
        // A row's second line (what the agent asks) opens and closes the row, and the rows and cards below follow at
        // the same pace.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.base)
            ctx.timingFunction = Motion.soft
            // The Chats row's bubble follows the work of every chat of the profile, in its rows or not.
            let chatsRow = app.repos.first(where: NoProject.holds).flatMap { node("p:" + $0.id) }
            let rows = rows(showing: changed).union([chatsRow].compactMap { $0 })
            rows.forEach(refreshCell)
            updateCard(only: rows)
        }
        updateHeaders()
    }
    /// The rows to show for these sessions: each agent's row, its parent's row, and the rows above them.
    func rows(showing sessions: [Session]) -> Set<Node> {
        var nodes: Set<Node> = []
        for session in sessions {
            for id in [session.id, session.parent].compactMap({ $0 }) {
                if let found = node("a:" + id) { nodes.insert(found) }
            }
            if session.role == .overview, let row = node("s:" + TabURI.overview) { nodes.insert(row) }
            var above = session.worktreeId.flatMap(workspaceNode)
            while let parent = above {
                nodes.insert(parent)
                above = outline.parent(forItem: parent) as? Node
            }
        }
        return nodes
    }

    /// Starts an inline rename, like Finder's, of a workspace's name, or with `project` of the project's own name.
    /// Returns false when the list has no such row (its server's header is folded).
    @discardableResult func startRename(_ id: String, project: Bool = false) -> Bool {
        guard let node = project ? node("p:" + id) : workspaceNode(id) else {
            return chats?.startRename(id, project: project) ?? false
        }
        // The File menu's command can ask for a row that is out of sight, which the row's own menu never does. A folded
        // project opens first, as it does when its group comes on screen, and the list scrolls to the row.
        if let above = outline.parent(forItem: node) as? Node, isCollapsed(above) {
            unfold(above)
            return startRename(id, project: project)   // the rows were made again
        }
        // The row of the chat alone in the group has the chat's name, so that is what it renames.
        if !project, case .agent(let chat) = node.kind {
            AgentActions(app).rename(chat)
            return true
        }
        let row = outline.row(forItem: node)
        guard row >= 0, let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell else {
            return false
        }
        outline.scrollRowToVisible(row)
        renaming = (id, project)
        cell.beginEditing(delegate: self, project: project)
        return true
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let (id, project) = renaming, let field = notification.object as? NSTextField else { return }
        renaming = nil
        field.isEditable = false
        field.drawsBackground = false
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        if project {
            // An empty name gives the project back the name of its folder.
            if name != app.repo(id)?.name {
                Task { await app.call(RepoRename(id: id, name: name)) }
            } else {
                refreshCell("p:" + id)
            }
        } else if !name.isEmpty, name != app.worktree(id)?.displayName {
            Task { await app.call(WorktreeNote(id: id, note: name)) }
        } else if let node = workspaceNode(id) {
            refreshCell(node.key)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        outline.menuClosed()
        app.arrangement.colorPreview = nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let app = self.app
        menu.removeAllItems()
        card.close()
        guard let node = outline.item(atRow: outline.menuRow) as? Node else { return emptySpaceMenu(menu) }
        let picked = outline.selectedRowIndexes
        if picked.count > 1, picked.contains(outline.menuRow) {
            bulkMenu(menu, picked.compactMap { outline.item(atRow: $0) as? Node })
            return
        }
        switch node.kind {
        case .project(let id):
            guard let repo = app.repo(id) else { return }
            if NoProject.holds(repo) { return noProjectMenu(menu, repo, node) }
            if app.missingFolders.contains(repo.path) {   // as the row says; checked off the main thread
                menu.add(String(localized: "Locate…")) { WorkspaceActions(app).relocate(repo) }
                menu.add(String(localized: "Remove from Kelp…")) { WorkspaceActions(app).removeProject(repo) }
                return
            }
            builtinItems(menu, node.kind)
            menu.add(String(localized: "New Chat")) { [weak self] in self?.newChat(id) }
            menu.add(String(localized: "New Group")) { app.workbench.newGroup(repo: id) }
            app.workbench.addWindowItems(to: menu, workspace: mainWorkspace(of: repo, among: app.openWorkspaces)?.id)
            menu.addItem(.separator())
            menu.add(String(localized: "Rename Project")) { [weak self] in self?.startRename(id, project: true) }
            colorItem(menu, id)
            if app.arrangement.showsProfiles { menu.add(String(localized: "Profile"), submenu: profileMenu(repo)) }
            Mutes.addItem(to: menu, node.muteIds, in: app)
            menu.add(String(localized: "Collapse Other Projects")) { [weak self] in
                self?.foldProjects(except: node.key)
            }
            WorkspaceActions(app).addDevContainer(to: menu, repo)
            menu.addItem(.separator())
            WorkspaceActions.addLocate(to: menu, path: repo.path)
            menu.addItem(.separator())
            if WorkspaceActions.cleansWorktrees(repo) {
                menu.add(String(localized: "Remove Clean Worktrees…")) {
                    WorkspaceActions(app).removeCleanWorktrees(repo)
                }
            }
            menu.add(String(localized: "Remove Project…")) { WorkspaceActions(app).removeProject(repo) }
        case .workspace(let id):
            builtinItems(menu, node.kind)
            workspaceMenu(menu, id)
        case .agent(let sid):
            builtinItems(menu, node.kind)
            if let group = node.aloneIn { builtinItems(menu, .workspace(group)) }
            menu.add(String(localized: "Rename…")) { AgentActions(app).rename(sid) }
            menu.add(String(localized: "Hand Off to"), submenu: AgentActions(app).handoffMenu(sid))
            AgentActions(app).addFork(to: menu, sid)
            AgentActions(app).addMove(to: menu, sid)
            menu.add(String(localized: "Copy Link")) { AgentActions(app).copyLink(sid) }
            ChatSharing.of(app).addItem(to: menu, sid)
            menu.add(String(localized: "Copy Context")) { AgentActions(app).copyContext(sid) }
            // The chat's group, as ⌥-click on the row does (SidebarController+Outline), which the tip tells.
            app.workbench.addWindowItems(
                to: menu, workspace: app.session(sid)?.worktreeId,
                tip: String(localized: "⌥-click the chat’s row: the same"))
            menu.addItem(.separator())
            if let session = app.session(sid),
                NoProject.holds(app.worktree(session.worktreeId).flatMap { app.repo($0.repoId) })
            {
                WorkspaceActions.addLocate(to: menu, path: session.cwd)   // the chat's own folder, with its results
            } else {
                moveItems(menu, chat: sid)
            }
            if app.session(sid)?.unread == false {
                menu.add(String(localized: "Mark as Unread")) { AgentActions(app).markUnread(sid) }
            } else if app.session(sid)?.shownStatus == .done {
                // A finished chat waits to be seen. This marks it read by hand, as looking at it would.
                menu.add(String(localized: "Mark as Read")) { [app] in Task { await app.call(SessionMarkRead(id: sid)) }
                }
            }
            Mutes.addItem(to: menu, node.muteIds, in: app)
            parkItem(menu, sid)
            menu.addItem(.separator())
            menu.add(String(localized: "Restart")) { AgentActions(app).restart(sid) }
            menu.add(String(localized: "Close Chat")) { app.workbench.closeChat(session: sid) }
            if let group = app.worktree(node.aloneIn) {
                menu.addItem(.separator())
                archiveItems(menu, group)
            }
        case .host:
            builtinItems(menu, node.kind)
        case .screen(let uri):
            if app.workbench.closes(screen: uri) {
                menu.add(String(localized: "Close")) { app.workbench.close(screen: uri) }
            }
            if uri == TabURI.overview {
                let kept = app.settings[SettingKeys.overviewRow]
                menu.add(kept ? String(localized: "Hide Agents Overview") : String(localized: "Keep in Sidebar")) {
                    app.workbench.keep(overviewRow: !kept)
                }
            }
        case .parked, .files, .file, .pages, .page, .older: break
        }
    }

    /// Adds what the built-ins offer for the row (`Contributions.rowMenu`) at the top of the row's menu.
    private func builtinItems(_ menu: NSMenu, _ row: SidebarItem.Kind) {
        for add in app.extensions.all.rowMenu { add(row, menu) }
    }

    /// The menu of the No Project row: chats and the row's folder. There is nothing to rename, colour or remove,
    /// because the row is Kelp's own.
    private func noProjectMenu(_ menu: NSMenu, _ repo: Repo, _ node: Node) {
        let app = self.app
        menu.add(String(localized: "New Chat")) { [weak self] in self?.newChat(repo.id) }
        menu.add(String(localized: "New Chat in Folder…")) { app.noProject.newChat(inFolderOf: repo) }
        menu.addItem(.separator())
        Mutes.addItem(to: menu, node.muteIds, in: app)
        WorkspaceActions.addLocate(to: menu, path: repo.path)
    }

    /// The menu for the empty space under the rows: the ways to add a project, as the + shows them, and how the list
    /// looks.
    private func emptySpaceMenu(_ menu: NSMenu) {
        let app = self.app
        for id in ["workspace.addProject", "workspace.cloneRepository", "workspace.addRemote"] {
            if let command = app.extensions.command(id) { menu.add(command.title) { app.extensions.run(id) } }
        }
        menu.addItem(.separator())
        menu.addChoiceMenu(SettingKeys.sidebarOrder, app, title: String(localized: "Project Order"))
        menu.addChoiceMenu(SettingKeys.rowHeight, app, title: String(localized: "Row Height"))
        menu.addChoiceMenu(SettingKeys.projectColor, app, title: String(localized: "Project Color"))
        menu.addChoiceMenu(SettingKeys.closeEmptyGroups, app, title: String(localized: "Close Empty Groups"))
        menu.addToggle(SettingKeys.gitBadges, app, title: String(localized: "Changes and Pull Requests"))
        menu.addToggle(SettingKeys.projectsBar, app, title: String(localized: "Projects Bar"))
        menu.addItem(.separator())
        menu.addSettingsLink(String(localized: "Sidebar Settings…"), section: "appearance", group: "Sidebar", app)
    }

    /// The menu items for a project's colour: a row of dots, or Color ▸ for VoiceOver and the keyboard, which can only
    /// reach the items of a menu.
    private func colorItem(_ menu: NSMenu, _ id: String) {
        let app = self.app, now = app.arrangement.projectColors[id]
        let arrangement = app.arrangement
        menu.addColor(
            chosen: now, previewing: { arrangement.colorPreview = (id, $0) },
            left: { arrangement.colorPreview = nil }
        ) { arrangement.projectColors[id] = $0 }
    }

    /// Profile ▸: the profiles, the project's checked. Picking another moves the project there (`AppModel.move`).
    func profileMenu(_ repo: Repo) -> NSMenu {
        let app = self.app, now = app.arrangement.profileId(ofProject: repo.id), menu = NSMenu()
        for profile in app.arrangement.profiles {
            let item = menu.add(profile.title) { Task { await app.arrangement.move(project: repo, to: profile.id) } }
            item.show(profile.avatar.resized(Metrics.appIcon))
            item.state = profile.id == now ? .on : .off
        }
        return menu
    }

    /// Adds Park ▸ with how long to park the chat, or Unpark once it is parked.
    private func parkItem(_ menu: NSMenu, _ sid: String) {
        let app = self.app
        if app.arrangement.isParked(sid) {
            menu.add(String(localized: "Unpark")) { app.arrangement.unpark(sid) }
            return
        }
        let times = NSMenu()
        for (title, until) in Parking.choices() { times.add(title) { app.arrangement.park(sid, until: until) } }
        menu.add(String(localized: "Park"), submenu: times)
    }

    /// The items in the menu on a group's heading.
    private func workspaceMenu(_ menu: NSMenu, _ id: String) {
        let app = self.app
        guard let worktree = app.worktree(id) else { return }
        menu.add(String(localized: "Rename")) { [weak self] in self?.startRename(id) }
        app.workbench.addWindowItems(to: menu, workspace: id)
        menu.addItem(.separator())
        Mutes.addItem(to: menu, [id], in: app)
        WorkspaceActions.addLocate(to: menu, path: worktree.path)
        menu.addItem(.separator())
        archiveItems(menu, worktree)
    }

    /// Puts a group away or takes it apart: on its own row, and on the row of the chat alone in it.
    private func archiveItems(_ menu: NSMenu, _ worktree: Worktree) {
        let app = self.app
        if worktree.path == app.repo(worktree.repoId)?.path {
            // For a workspace, Archive pauses its agents and keeps its tabs (Window › Archived Workspaces brings it
            // back). With ⌥ the item closes it instead, which ends its agents. The project's folder is untouched
            // either way.
            menu.add(String(localized: "Archive")) { WorkspaceActions(app).archive(worktree) }
            let close = menu.add(String(localized: "Close Group")) { WorkspaceActions(app).close(worktree) }
            close.isAlternate = true
            close.keyEquivalentModifierMask = .option
        } else {
            menu.add(String(localized: "Archive")) { WorkspaceActions(app).archive(worktree) }
            menu.add(String(localized: "Delete Folder & Branch…")) { WorkspaceActions(app).delete(worktree) }
        }
    }
}

extension SidebarController {
    /// The menu for several selected rows, with what applies to all of them.
    func bulkMenu(_ menu: NSMenu, _ nodes: [Node]) {
        let app = self.app
        let ws = nodes.compactMap { node -> Worktree? in
            switch node.kind {
            case .workspace(let id): app.worktree(id)
            case .agent: nil   // picked as a chat, also when it is alone in its group
            default: app.worktree(node.workspace)
            }
        }
        let picked = nodes.compactMap { node -> String? in
            switch node.kind {
            case .agent(let id): id
            default: nil
            }
        }
        let inside = app.sessions.filter { session in
            ws.contains { $0.id == session.worktreeId } && session.isChat && session.status != .exited
        }
        .map(\.id)
        let agents = Array(Set(picked + inside))
        if agents.contains(where: { app.session($0)?.unread == true }) {
            menu.add(String(localized: "Mark as Read")) {
                for id in agents where app.session(id)?.unread == true {
                    Task { await app.call(SessionMarkRead(id: id)) }
                }
            }
        }
        if !ws.isEmpty { menu.add(String(localized: "Close \(ws.count) Groups…")) { WorkspaceActions(app).close(ws) } }
        if picked.count > 1, Set(picked.compactMap { movable($0)?.repoId }).count == 1,
            picked.allSatisfy({ movable($0) != nil })
        {
            menu.add(String(localized: "Move \(picked.count) Chats to New Group")) {
                Task { await WorkspaceActions(app).newGroup(from: picked) }
            }
        }
        if !picked.isEmpty {
            menu.addItem(.separator())
            menu.add(String(localized: "Stop \(Set(picked).count) Agents…")) {
                AgentActions(app).stop(Array(Set(picked)))
            }
        }
    }
}
