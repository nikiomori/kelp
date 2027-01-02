// How an editor area arranges its panes: agents side by side, all in one beside a web page, or as the user puts them.
import Core
import WorkbenchKit

extension EditorArea {
    /// Arranges agents side by side, the default: each running agent gets a pane of its own, and terminals, commands,
    /// files and paused or ended agents share one more pane (a paused agent that is shown would wake). Beside a web
    /// page they are all in one, until it's gone. It runs as tabs come and go, and returns true if the panes on show
    /// moved.
    @discardableResult
    func arrange() -> Bool {
        var old = layout, all = old
        all.unfold()
        if all.manual != true { all.tile(all.allTabs.filter { isAwake($0) == true }.map(\.id)) }
        var next = all
        if app.workbench.hasOnePane(workspaceId) {
            next = old
            next.fold(from: all)
            putPageBehind(&next)
        }
        guard next != old else { return false }
        layout = next
        (old.folded, next.folded) = (nil, nil)
        return next != old
    }
    /// Whether a tab's agent runs; nil when it isn't an agent's. One whose connection dropped runs on and keeps its
    /// pane, until its server is known not to answer. What a terminal does to reach it moves no pane: a try has the
    /// record say "idle" and then "lost" again, and a pane that moved would try anew.
    func isAwake(_ tab: TabRef) -> Bool? {
        guard TabURI.scheme(tab.uri) == "session", let session = app.session(TabURI.body(tab.uri)), session.isAgent
        else { return nil }
        if app.workbench.isUnreachable(session) { return false }
        if session.connectionLost { return running.contains(session.id) }
        return session.status != .exited && session.status != .paused
    }
    /// What a pane shows once its tab in sight closed is the nearest one that runs: a paused chat isn't woken by that.
    func passOverPaused(_ pane: String) {
        guard let group = layout.groups[pane], let at = group.tabs.firstIndex(where: { $0.id == group.selected }),
            isAwake(group.tabs[at]) == false
        else { return }
        let runs = { [self] (tab: TabRef) in isAwake(tab) != false }
        if let near = group.tabs[..<at].last(where: runs) ?? group.tabs[at...].first(where: runs) {
            layout.groups[pane]?.selected = near.id
        }
    }
    /// The one pane beside a web page shows a chat, and not one of its pages: the chat that opened that, or else the
    /// one used last.
    private func putPageBehind(_ layout: inout WorkspaceLayout) {
        guard let group = layout.focusedGroup, let page = group.selectedTab, app.workbench.isPage(page.uri) else {
            return
        }
        let others = group.tabs.filter { !app.workbench.isPage($0.uri) && isAwake($0) != false }
        let opener = ChatTabs(app: app).openers(page, driven: ChatTabs.drivers(in: workspaceId, app)).last
        let chats = [opener, app.workbench.lastSession].compactMap { $0.map(TabURI.session) }
        let next = chats.compactMap { uri in others.first { $0.uri == uri } }.first ?? others.first
        if let next { layout.groups[group.id]?.selected = next.id }
    }

    /// The tabs of a pane's strip, and the pages listed under it: those of the chat in front. In the one pane beside a
    /// web page each chat lists its own pages, which show there, and the strip has none of them.
    func rows(of group: GroupModel) -> (strip: [TabRef], pages: [TabRef]) {
        let lists = lists(in: group), front = group.selectedTab.flatMap(Self.chat).map(ChatTabs(app: app).chat(of:))
        // Those that stand small are listed while one of them has the pages' half, and no picture shows them.
        let small = front.map(layout.smallPages(of:)) ?? []
        let shown = app.workbench.pageBeside(workspaceId).map { id in small.contains { $0.id == id } } == true
        return (
            group.tabs.filter { lists[$0.id] == nil },
            group.tabs.filter { front != nil && lists[$0.id] == front } + (shown ? small : [])
        )
    }
    /// The chat that lists each page, by the page's tab.
    private func lists(in group: GroupModel) -> [String: String] {
        let pages = group.tabs.filter { $0.id != group.selectedTab?.id && app.workbench.isPage($0.uri) }
        guard !pages.isEmpty, app.workbench.hasOnePane(workspaceId) else { return [:] }
        let chats = ChatTabs(app: app), driven = ChatTabs.drivers(in: workspaceId, app)
        let here = Set(group.tabs.compactMap(Self.chat).map(chats.chat(of:)))
        return pages.reduce(into: [:]) { lists, page in
            if let chat = chats.openers(page, driven: driven).last, here.contains(chat) { lists[page.id] = chat }
        }
    }

    /// The other tabs of the row that tab `id` is in, or with `toRight` only those after it. Close Other Tabs and Close
    /// Tabs to the Right take these, from a tab's own menu and as commands on the focused tab. The pages a chat lists
    /// go with it.
    package func tabs(beside id: String, toRight: Bool = false) -> [TabRef] {
        guard let group = layout.group(of: id).flatMap({ layout.groups[$0] }) else { return [] }
        let lists = lists(in: group), row = group.tabs.filter { lists[$0.id] == lists[id] }
        let gone = toRight ? Array(row.drop { $0.id != id }.dropFirst()) : row.filter { $0.id != id }
        let chats = Set(gone.compactMap(Self.chat))
        return gone + group.tabs.filter { lists[$0.id].map(chats.contains) == true }
    }

    /// The tab `offset` steps along the strip. A page that shows in the pages' half is no step: this pane would stay
    /// where it is.
    package func cycleTab(_ offset: Int) {
        guard let group = layout.focusedGroup else { return }
        var steps = layout
        steps.groups[group.id]?.tabs = rows(of: group).strip.filter {
            $0.id == group.selectedTab?.id || !staysBehind($0.uri, in: group.id)
        }
        if let id = steps.tab(cycling: offset) { select(id) }
    }
    package func selectTab(index: Int) {
        guard let tabs = layout.focusedGroup.map({ rows(of: $0).strip }), tabs.indices.contains(index) else { return }
        select(tabs[index].id)
    }

    /// The title bar's button and ⌃⌘T: puts agents side by side, or every tab back in one pane, which is then arranged
    /// by hand.
    func toggleSideBySide() {
        let on = layout.manual == true || app.workbench.hasOnePane(workspaceId)
        zoomed = nil
        layout.manual = on ? nil : true
        layout.allBesidePage = on && app.workbench.isTight(workspaceId) ? true : nil
        if on { arrange() } else { layout.tile([]) }
        render()
        focusSelected()
    }

    /// Called after a split or a tab dragged to another pane. From then on the panes stay as the user puts them, and
    /// agents no longer tile. Those that are one beside a web page don't come back.
    func arrangedByHand() {
        guard layout.manual != true else { return }
        layout.folded = nil
        layout.manual = true
    }

    /// Whether a tab chosen in pane `gid` leaves what is in sight there. A web page has the pages' half, unless there
    /// is nothing else to show here. What opens while you do something else (`staying`) waits beside a web page, where
    /// one pane is all there is room for.
    func staysBehind(_ uri: String, in gid: String?) -> Bool {
        let bench = app.workbench, front = gid.flatMap { layout.groups[$0]?.selectedTab }
        guard let front, bench.hasPageBeside(workspaceId) else { return false }
        return bench.isPage(uri) && !bench.isPage(front.uri) || staying != nil && bench.hasOnePane(workspaceId)
    }
}
