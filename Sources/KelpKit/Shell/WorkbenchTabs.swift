import AppKit
import Core
import WorkbenchKit

/// The tabs of a loaded workspace (one shown lately, whose tabs live on while another workspace is on screen), for
/// whatever acts in them without showing the workspace, such as an agent's `kelp browser` in its page tab.
@MainActor
extension Workbench {
    /// The workspace's tabs, or nil while it isn't loaded.
    package func loadedTabs(_ workspace: String) -> [TabRef]? { editors?.area(workspace)?.layout.allTabs }

    /// What a tab of the workspace shows, made if it wasn't made yet (or nil then, without `makes`).
    package func content(_ tab: TabRef, in workspace: String, makes: Bool = true) -> TabContent? {
        let area = editors?.area(workspace)
        return makes ? area?.content(tab) : area?.contents[tab.id]
    }

    /// The workspace and the tab that hold `content`.
    package func place(of content: TabContent) -> (workspace: String, tab: String)? {
        guard let area = editors?.area(holding: content),
            let tab = area.contents.first(where: { $0.value === content })?.key
        else { return nil }
        return (area.workspaceId, tab)
    }

    /// Opens `uri` in a new pane to the right and leaves the keys where they are (`kelp open` without `--focus`),
    /// whether or not the workspace is on screen. A new shared browser page can opt out of reusing an open tab. What a
    /// chat's words name (`session`) comes over the chat next door where there's no room for one more pane.
    package func openBeside(_ uri: String, in workspace: String, of session: String? = nil, reuse: Bool = true)
        -> TabRef?
    {
        guard let area = editors?.area(workspace) else { return nil }
        if editors?.current === area {
            if let pane = session.flatMap({ area.nextDoor(to: $0, for: uri) }) {
                return area.showAside(uri, beside: pane, forYou: true)
            }
            return area.showAside(uri, split: .right, reuse: reuse, forYou: true)
        }
        return area.open(uri, split: .right, focus: false, reuse: reuse)
    }

    /// Opens a page for `session` to work in. It stands small over its chat, so no pane moves and the keys stay where
    /// they are. One that no chat here opened (a script's, a terminal's) comes in a pane, behind what the user does.
    package func openPage(_ uri: String, for session: String?, in workspace: String, reuse: Bool = true) -> TabRef? {
        guard let area = editors?.area(workspace) else { return nil }
        let chat = session.map(ChatTabs(app: app).chat(of:))
        guard let chat, app.session(chat)?.isAgent == true, area.layout.tab(uri: TabURI.session(chat)) != nil else {
            return editors?.current === area
                ? area.showAside(uri, split: .right, reuse: reuse)
                : area.open(uri, split: .right, focus: false, reuse: reuse)
        }
        return area.layout.addSmall(uri, by: chat)
    }

    /// Opens a tab in a workspace that isn't on screen, without showing it (for a run started there).
    package func openInBackground(_ uri: String, workspace id: String) {
        if open(screen: uri) { return }
        window?.editors.openInBackground(uri, workspace: id)
    }

    /// `EditorArea.runURI`, for what Kelp itself asks to run.
    @_spi(Window) public func runURI(
        _ uri: String, split: SplitDirection? = nil, workspace: String? = nil, focus: Bool = true
    ) {
        if !focus, let away = awayBehindPage(workspace) { return openInBackground(uri, workspace: away) }
        area(workspace)?.runURI(uri, split: split, focus: focus)
    }
    /// `EditorArea.showAside`, for what an agent or a script asks to show. A screen of its own only gets its row, so
    /// what the user has on screen stays.
    func showAside(_ uri: String, split: SplitDirection? = nil, workspace: String? = nil) {
        if open(screen: uri) { return }
        if let away = awayBehindPage(workspace) { return openInBackground(uri, workspace: away) }
        area(workspace)?.showAside(uri, split: split, forYou: true)
    }
    /// The workspace, when it would have to be shown first and a page has the window.
    private func awayBehindPage(_ workspace: String?) -> String? {
        guard sight == .web, let id = workspace ?? workspaceId, id != workspaceId || page != nil else { return nil }
        return id
    }

    package func selectTab(_ id: String, in workspace: String) {
        guard let area = editors?.area(workspace), area.layout.allTabs.contains(where: { $0.id == id }) else { return }
        area.select(id, focus: false)
    }
}
