// Renaming a group or a project in the sidebar: in its row, as Finder does, or in a sheet while the list is a strip.
import AppKit
import Core
import DesignKit

extension SidebarController {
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
        if outline.isHiddenOrHasHiddenAncestor {   // the list is a strip, which has no room to type in
            let old = project ? app.repo(id)?.name : app.worktree(id)?.displayName
            Task {
                let name = await prompt(String(localized: "Rename"), "", initial: old ?? "")
                if let name { rename(id, project: project, to: name) }
            }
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
        rename(id, project: project, to: field.stringValue)
    }
    private func rename(_ id: String, project: Bool, to typed: String) {
        let name = typed.trimmingCharacters(in: .whitespaces)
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
}
