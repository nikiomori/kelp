import Core
import WorkbenchKit

/// Pages that take the workspace's place: a server's, and the screens that belong to no project
/// (`TabProvider.ownScreen`, Agents Overview).
@MainActor
extension Workbench {
    /// Shows a page in place of the workspace (`page`).
    @_spi(Window) public func show(page uri: String) {
        guard !raiseOwnWindow(uri) else { return }
        showChats()
        guard page != uri, window?.showPage(uri) == true else { return }
        page = uri
        open(screen: uri)
        noteShown()
    }

    /// The screens with a row over the projects: the open ones, and Agents Overview, open or not, unless the user hid
    /// its row. Hidden, it still comes back while its chat needs the user, because the row is where it says so.
    @_spi(Window) public var screenRows: [String] {
        let stays =
            (app.settings[SettingKeys.overviewRow] || overviewChat?.wantsYou == true)
            && app.extensions.ownScreen(TabURI.overview) != nil
        return stays && !screens.contains(TabURI.overview) ? [TabURI.overview] + screens : screens
    }
    /// Whether a screen's row goes when it's closed (`screenRows`).
    @_spi(Window) public func closes(screen uri: String) -> Bool {
        uri != TabURI.overview || !app.settings[SettingKeys.overviewRow]
    }
    /// Takes Agents Overview's row out of the sidebar, its page with it, or keeps it there again.
    @_spi(Window) public func keep(overviewRow on: Bool) {
        app.settings.set(SettingKeys.overviewRow, on)
        if !on { close(screen: TabURI.overview) }
    }

    /// The chat Agents Overview talks through, while there is one.
    package var overviewChat: Session? { app.sessions.last { $0.role == .overview && $0.status != .exited } }

    /// Shows Agents Overview with its chat on the page.
    func show(overviewChat id: String) {
        chatOnPage = id
        show(page: TabURI.overview)
        window?.editors.page?.focus()
    }

    /// Whether the user is looking at the agent's tab, so no notification is needed for it.
    func isViewing(session id: String) -> Bool {
        activeWindow?.isKeyWindow == true && shows(session: id)
    }
    /// Whether the agent's tab is the one in use in the window in front.
    func shows(session id: String) -> Bool {
        guard chatsInSight else { return false }
        if page == TabURI.overview { return (chatOnPage ?? overviewChat?.id) == id }
        return editorInSight?.layout.focusedGroup?.selectedTab?.uri == TabURI.session(id)
    }

    /// The chats being looked at in the window in front, or nil when it shows none, or has a page over them.
    @_spi(Window) public func attendedInFront() -> [String]? {
        guard chatsInSight else { return nil }
        if let editor = editorInFront() { return editor.sessionsInSight }
        // The page's foot says Overview's last words, so its chat is looked at there too.
        guard page == TabURI.overview, let chat = chatOnPage ?? overviewChat?.id, let front = activeWindow,
            front.isKeyWindow, front.occlusionState.contains(.visible)
        else { return nil }
        return [chat]
    }

    /// Notes that a screen of its own is open, which gives it its row, and says whether `uri` is one.
    @discardableResult func open(screen uri: String) -> Bool {
        guard app.extensions.ownScreen(uri) != nil else { return false }
        if !screens.contains(uri) { screens.append(uri) }
        return true
    }

    /// Closes a screen of its own: its row goes, and the workspace behind it is back.
    @_spi(Window) public func close(screen uri: String) {
        screens.removeAll { $0 == uri }
        window?.editors.screens[uri] = nil
        guard page == uri else { return }
        if let id = mainWorkspaceId ?? workspaceId ?? app.openWorkspaces.first?.id {
            return show(workspace: id, comes: false)
        }
        page = nil
        window?.showWorkspace(nil)
    }

    /// Takes the screens of their own out of a workspace's tabs, where an older Kelp opened Agents Overview.
    func dropScreens(fromTabsOf id: String) {
        for tab in layouts[id].allTabs where app.extensions.ownScreen(tab.uri) != nil { layouts[id].remove(tab.id) }
    }
}
