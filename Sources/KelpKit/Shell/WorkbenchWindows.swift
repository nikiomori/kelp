import AppKit
import Core

/// Groups in windows of their own (`OwnWindow`). The window with the keyboard decides which workspace is on screen
/// (the main window's, or the group whose own window has the keyboard), and the sidebar, the inspector and every
/// command follow it.
@MainActor
extension Workbench {
    @_spi(Window) public func inOwnWindow(_ id: String?) -> Bool { window?.editors.ownWindow(id) != nil }

    /// Whether the workspace is shown somewhere: in the main window (not under a page) or in a window of its own.
    func isOnScreen(_ id: String) -> Bool {
        id == workspaceId || id == mainWorkspaceId && page == nil || inOwnWindow(id)
    }

    /// Moves a group into a window of its own, or back into the main window, from the group's row. This is kept across
    /// launches.
    func toggleOwnWindow(_ id: String) {
        if inOwnWindow(id) { returnToMain(id) } else { moveToOwnWindow(id) }
    }

    /// Adds the window items to a group heading's menu, to a project row's menu (for the project's own screen) and to
    /// a chat's (for its group): "Open in Own Window" (ticked while the group is in its own window, with `tip` under
    /// it), and keeping its layout as a template.
    @_spi(Window) public func addWindowItems(to menu: NSMenu, workspace id: String?, tip: String? = nil) {
        guard let id else { return }
        let app = self.app
        let own = menu.add(String(localized: "Open in Own Window")) { app.workbench.toggleOwnWindow(id) }
        own.state = inOwnWindow(id) ? .on : .off
        own.toolTip = tip
        menu.add(String(localized: "Save Layout as Template…")) {
            Task { await LayoutTemplates(app: app).save(from: id) }
        }
    }

    @_spi(Window) public func moveToOwnWindow(_ id: String) {
        guard let editors = window?.editors, app.worktree(id) != nil else { return }
        // The main window shows what was there before, instead of nothing.
        let next = recentWorkspaces.first { $0 != id && !inOwnWindow($0) && app.worktree($0) != nil }
        let fromMain = mainWorkspaceId == id
        editors.moveToOwnWindow(id, next: fromMain ? next : nil)
        // A server's page shown over the group is dropped (the main window shows `next`), and the server's row opens
        // it again.
        if fromMain { page = nil }
        saveOwnWindows()
        ownWindowBecameKey(id)
    }

    /// Called when the group's own window closed. The group, with all its tabs, moves into the main window, in front.
    func returnToMain(_ id: String) {
        window?.editors.leaveOwnWindow(id)
        saveOwnWindows()
        show(workspace: id, comes: false)
        bringToFront()
    }

    func ownWindowBecameKey(_ id: String) {
        window?.editors.becameKey(id)
        guard workspaceId != id else { return }
        workspaceId = id
        noteShown()
        history.visit(id)
    }

    /// Called when the main window got the keyboard back from a group's own window, or when that group went away with
    /// its window (because it was removed elsewhere, see `EditorHost.refresh`). The main window's workspace is then the
    /// one on screen.
    @_spi(Window) public func mainWindowBecameKey() {
        guard inOwnWindow(workspaceId) || app.worktree(workspaceId) == nil else { return }
        window?.editors.becameKey(nil)
        guard let main = mainWorkspaceId else { return }
        workspaceId = main
        noteShown()
        history.visit(main)
    }

    /// Reopens the groups that were in windows of their own. It runs at launch, after the main window shows its
    /// workspace.
    @_spi(Window) public func reopenOwnWindows() {
        for id in app.uiState.strings(Self.ownWindowsKey) where app.worktree(id) != nil { moveToOwnWindow(id) }
        for uri in app.uiState.strings(Self.pageWindowsKey) { openInOwnWindow(uri) }
    }

    /// Opens a server's or machine's page (`host:`, `vm:`) in a window of its own, from its row's menu; if the page is
    /// already in one, that window comes to the front. The window is kept across launches, and a server's page
    /// reconnects then the same way it does when opened by hand.
    package func openInOwnWindow(_ uri: String) {
        guard !raiseOwnWindow(uri), let page = app.extensions.tabProvider(for: uri)?.make(uri) else { return }
        let app = self.app
        let made = OwnWindow(app: app, name: "page." + uri, content: page.view, beside: window?.window) {
            page.title
        } closed: {
            Task {
                guard await page.close() else { return }
                app.workbench.pageWindows.removeValue(forKey: uri)?.close()
                app.workbench.savePageWindows()
            }
        }
        pageWindows[uri] = made
        savePageWindows()
        made.showWindow(nil)
        page.focus()
    }

    /// When what's asked for is in a window of its own, brings that window to the front instead and returns true.
    func raiseOwnWindow(_ uri: String) -> Bool {
        guard let made = pageWindows[uri] else { return false }
        made.showWindow(nil)
        return true
    }

    /// The page window that has the keys. While there is one, no editor area has the keyboard (`editor`), and ⌘W closes
    /// the page window.
    @_spi(Window) public var keyPageWindow: OwnWindow? { pageWindows.values.first(where: \.hasKeys) }

    /// Called when one of Kelp's windows was covered, minimized or seen again. Kelp counts as away (`AppModel.setAway`)
    /// only while no window that shows a workspace or a page is seen: the main window, a group's own window, or a
    /// server's or machine's page window.
    /// `seen` lets a test say what is seen (its windows are never on screen).
    @_spi(Window) public func sightChanged(seen: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }) {
        let groups = window?.editors.ownWindowIds.map { window?.editors.ownWindow($0) } ?? []
        let places = [window?.window] + groups + pageWindows.values.map(\.window)
        app.setAway(!places.contains { $0.map(seen) ?? false })
    }

    /// The editor area someone can be reading: the one with the keyboard, or beside the page that has it, while its
    /// window (the main one, or the group's own) is the key window and seen. `front` lets a test say which window is in
    /// front (its windows never are).
    func editorInFront(
        _ front: (NSWindow) -> Bool = { $0.isKeyWindow && $0.occlusionState.contains(.visible) }
    ) -> EditorArea? {
        activeWindow.map(front) == true ? editorInSight : nil
    }

    private static let pageWindowsKey = "workbench.pageWindows"
    private func savePageWindows() {
        app.uiState[Self.pageWindowsKey] = .array(pageWindows.keys.sorted().map(JSONValue.string))
    }

    private static let ownWindowsKey = "workbench.ownWindows"
    private func saveOwnWindows() {
        app.uiState[Self.ownWindowsKey] = .array((window?.editors.ownWindowIds ?? []).sorted().map(JSONValue.string))
    }
}
