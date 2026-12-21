import Core

/// Pages that take the workspace's place: a server's, and the screens that belong to no project
/// (`TabProvider.ownScreen`, Agents Overview).
@MainActor
extension Workbench {
    /// Shows a page in place of the workspace (`page`).
    func show(page uri: String) {
        guard !raiseOwnWindow(uri), page != uri, window?.showPage(uri) == true else { return }
        page = uri
        open(screen: uri)
        noteShown()
    }

    /// Notes that a screen of its own is open, which gives it its row, and says whether `uri` is one.
    @discardableResult func open(screen uri: String) -> Bool {
        guard app.extensions.ownScreen(uri) != nil else { return false }
        if !screens.contains(uri) { screens.append(uri) }
        return true
    }

    /// Closes a screen of its own: its row goes, and the workspace behind it is back.
    func close(screen uri: String) {
        screens.removeAll { $0 == uri }
        window?.editors.screens[uri] = nil
        guard page == uri else { return }
        if let id = mainWorkspaceId ?? workspaceId ?? app.openWorkspaces.first?.id { return show(workspace: id) }
        page = nil
        window?.showWorkspace(nil)
    }

    /// Takes the screens of their own out of a workspace's tabs, where an older Kelp opened Agents Overview.
    func dropScreens(fromTabsOf id: String) {
        for tab in layouts[id].allTabs where app.extensions.ownScreen(tab.uri) != nil { layouts[id].remove(tab.id) }
    }
}
