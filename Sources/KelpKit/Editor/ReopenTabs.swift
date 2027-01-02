import AppKit
import Core
import DesignKit
import WorkbenchKit

/// ⇧⌘T: a tab closed by hand comes back in its place. A file comes back at its line. A session closed in the last
/// minute comes back as it was, the same process (`AgentActions.hold`); after that an agent resumes its conversation,
/// and a terminal comes back as a new shell in its folder, since what it ran isn't run again. An agent's command that
/// ended well comes back with what it printed, not run again either (a release would go out twice).
extension EditorArea {
    /// Remembers a closing tab. Call it before the tab leaves the layout, while it still has a place.
    func rememberClosing(_ id: String) {
        guard let tab = layout.allTabs.first(where: { $0.id == id }),
            !["untitled", "prompt"].contains(TabURI.scheme(tab.uri))
        else { return }
        let uri = (contents[id] as? SavableTab).map(\.reopenURI) ?? tab.uri
        guard let uri else { return }   // nothing is left to reopen
        // A session's tab is closed by now, and the session may be held: out of `sessions` (`AgentActions.hold`).
        let sid = TabURI.body(tab.uri)
        let session = TabURI.scheme(tab.uri) == "session" ? app.session(sid) ?? app.onHold[sid] : nil
        let name = session.map(app.catalog.displayName) ?? contents[id]?.title
        let group = layout.group(of: id)
        app.workbench.closedTabs.remember(
            ClosedTab(
                uri: uri,
                title: name ?? URL(string: uri)?.lastPathComponent ?? uri,
                workspace: workspaceId,
                group: group, index: group.flatMap { layout.groups[$0]?.tabs.firstIndex { $0.id == id } },
                page: layout.isSmall(id) ? tab : nil))
    }

    /// Whether the closed tab is already on screen again: the same file or page, opened again since.
    func shows(_ closedTab: ClosedTab) -> Bool {
        layout.tab(uri: closedTab.uri) != nil
            || (TabURI.scheme(closedTab.uri) == "file" && layout.fileTab(sameFileAs: closedTab.uri) != nil)
    }

    func reopen(_ closedTab: ClosedTab) {
        guard TabURI.scheme(closedTab.uri) == "session" else {
            if app.extensions.tabProvider(for: closedTab.uri) == nil || shows(closedTab) {
                open(closedTab.uri)
            } else {
                place(closedTab)
            }
            return
        }
        let sid = TabURI.body(closedTab.uri)
        if app.onHold[sid] != nil {
            Task {
                if await AgentActions(app).unhold(sid) {
                    closed.remove(sid)
                    place(closedTab)
                } else {
                    restart(closedTab)   // its minute just ran out
                }
            }
            return
        }
        restart(closedTab)
    }

    /// Starts the session again in its old tab. The tab is placed first so the new session takes it. Otherwise the
    /// daemon's update puts the new session in whatever pane is focused.
    private func restart(_ closedTab: ClosedTab) {
        let sid = TabURI.body(closedTab.uri)
        guard let session = app.session(sid) else { return }
        closed.remove(sid)
        place(closedTab)
        if app.workbench.isAgentsDoneCommand(session) { return }   // its bar offers Restart
        if session.isTerminal {
            starter.newShell(like: session, inTabOf: closedTab.uri)
        } else {
            AgentActions(app).restart(sid)
        }
    }

    /// Closes several tabs one after another (Close Other Tabs, Close Tabs to the Right), so a tab that asks first asks
    /// alone. Sessions among them make one banner instead of one each: it names what went, and its Undo brings every
    /// tab back in its place.
    package func closeTabs(_ gone: [TabRef]) { Task { await closeTogether(gone) } }

    /// Closes the tabs and returns what one Undo brings back, the last closed first: files and pages, and sessions held
    /// for the minute (`AgentActions.hold`), each still running. Agents in the middle of a turn are asked about once
    /// for all, and Cancel closes nothing.
    @discardableResult
    func closeTogether(_ gone: [TabRef]) async -> [ClosedTab] {
        let before = app.workbench.closedTabs.all
        let ids = gone.count < 2 ? [] : gone.map(\.uri).filter { TabURI.scheme($0) == "session" }.map(TabURI.body)
        let working = ids.compactMap(app.session).filter(\.stopsWhenClosed).map(app.catalog.displayName)
        if let ask = Self.stopQuestion(tabs: gone.count, working: working) {
            guard await confirm(ask.question, detail: ask.detail, action: ask.action, destructive: true) else {
                return []
            }
        }
        let sessions = Set(ids)
        app.workbench.closingTogether.formUnion(sessions)
        for tab in gone { await closeTabAsking(tab.id) }
        app.workbench.closingTogether.subtract(sessions)
        var back = app.workbench.closedTabs.all.filter { closedTab in
            guard !before.contains(closedTab), closedTab.workspace == workspaceId else { return false }
            return TabURI.scheme(closedTab.uri) != "session" || app.onHold[TabURI.body(closedTab.uri)] != nil
        }
        if back.count > 1 { back = app.workbench.closedTabs.together(back) }   // ⇧⌘T brings them back whole too
        guard back.contains(where: { sessions.contains(TabURI.body($0.uri)) }) else { return back }
        Banner.show(
            Self.closedWords(back.reversed().filter { $0.page == nil }.map(\.title)),
            action: (String(localized: "Undo"), { [app] in app.workbench.undoClose(back) }),
            while: { [app] in app.workbench.areClosed(back.map(\.uri)) })
        return back
    }

    /// The question before tabs close together while agents among them are in the middle of a turn, or nil when none
    /// is: “Close 3 tabs? 2 agents are working.”
    static func stopQuestion(tabs: Int, working: [String]) -> (question: String, detail: String, action: String)? {
        guard let first = working.first else { return nil }
        let question =
            working.count == 1
            ? String(localized: "Close \(tabs) tabs? 1 agent is working.")
            : String(localized: "Close \(tabs) tabs? \(working.count) agents are working.")
        let detail =
            switch working.count {
            case 1: String(localized: "“\(first)” is in the middle of a turn. Closing stops its turn.")
            case 2:
                String(
                    localized: "“\(first)” and “\(working[1])” are in the middle of a turn. Closing stops their turns.")
            default:
                String(
                    localized:
                        "“\(first)”, “\(working[1])” and \(working.count - 2) more are in the middle of a turn. Closing stops their turns."
                )
            }
        return (question, detail, String(localized: "Close \(tabs) Tabs"))
    }

    /// The banner of tabs closed together: “Closed 4 tabs: npm run dev, zsh and 2 more.”
    static func closedWords(_ names: [String]) -> String {
        switch names.count {
        case ..<2: String(localized: "Closed “\(names.first ?? "")”.")
        case 2: String(localized: "Closed \(names.count) tabs: \(names[0]) and \(names[1]).")
        default: String(localized: "Closed \(names.count) tabs: \(names[0]), \(names[1]) and \(names.count - 2) more.")
        }
    }

    /// Brings tabs closed together back, the last closed first so each takes the slot it had: a held session the same
    /// process, once the daemon gave it back.
    func reopenInPlace(_ tabs: [ClosedTab]) async {
        for closedTab in tabs {
            let sid = TabURI.body(closedTab.uri)
            if TabURI.scheme(closedTab.uri) == "session", app.onHold[sid] != nil, await AgentActions(app).unhold(sid) {
                closed.remove(sid)
                place(closedTab)
            } else {
                reopen(closedTab)
            }
        }
    }

    /// Puts the closed tab back in its old pane and slot, unless that pane closed with its last tab.
    private func place(_ closedTab: ClosedTab) {
        // A page is small again over its chat, which came back first.
        if let page = closedTab.page, page.by?.last.flatMap({ layout.tab(uri: TabURI.session($0)) }) != nil {
            return layout.keepSmall(page)
        }
        let group = closedTab.group.flatMap { layout.groups[$0] == nil ? nil : $0 }
        let tab = layout.add(closedTab.uri, to: group, at: group == nil ? nil : closedTab.index)
        arrange()
        render()
        select(tab.id)
    }
}

extension Workbench {
    /// The closed tabs that can still come back, latest first: their workspace's row is still there and, for a session,
    /// its record too (a restart replaces it).
    var reopenableTabs: [ClosedTab] {
        closedTabs.all.filter { closedTab in
            guard let worktree = app.worktree(closedTab.workspace), !worktree.archived else { return false }
            let sid = TabURI.body(closedTab.uri)
            return TabURI.scheme(closedTab.uri) != "session" || app.session(sid) != nil || app.onHold[sid] != nil
        }
    }

    /// Remembers a chat that closes off screen, and its pages, which go with it.
    func remember(
        chat: TabRef, _ title: String, with pages: [TabRef], of layout: WorkspaceLayout, in workspace: String
    ) {
        let gone = (pages + [chat]).map { tab in
            ClosedTab(
                uri: tab.uri, title: tab == chat ? title : pageLooks[tab.id]?.title ?? tab.uri, workspace: workspace,
                group: layout.group(of: tab.id), index: nil, page: layout.isSmall(tab.id) ? tab : nil)
        }
        gone.forEach { closedTabs.remember($0) }
        if gone.count > 1 { _ = closedTabs.together(gone) }
    }

    /// Whether one of the tabs can still be brought back, as a banner's Undo would.
    package func areClosed(_ uris: [String]) -> Bool { closedTabs.all.contains { uris.contains($0.uri) } }

    /// Undo on the banner of a closed session's tab: the tab comes back, wherever it was closed.
    package func undoClose(session sid: String) {
        guard let closedTab = reopenableTabs.first(where: { $0.uri == TabURI.session(sid) }) else { return }
        reopenWhole(closedTab)
    }

    /// Undo on the banner of tabs closed together (`EditorArea.closeTogether`): they all come back in their places.
    func undoClose(_ tabs: [ClosedTab]) {
        guard let workspace = tabs.first?.workspace else { return }
        tabs.forEach { closedTabs.forget($0) }
        if workspace != workspaceId { show(workspace: workspace) }
        Task { await editor?.reopenInPlace(tabs) }
    }

    /// The tab ⇧⌘T brings back: the last one closed in the workspace on screen.
    @_spi(Window) public var nextClosedTab: ClosedTab? {
        reopenableTabs.first { $0.workspace == workspaceId && editor?.shows($0) != true }
    }

    /// ⇧⌘T: the last tab closed here, or the whole set closed with it (Close Other Tabs), as the banner's Undo does.
    func reopenClosedTab() {
        guard let closedTab = nextClosedTab else {
            NSSound.beep()
            return
        }
        reopenWhole(closedTab)
    }

    /// Brings a closed tab back with all that closed with it.
    private func reopenWhole(_ closedTab: ClosedTab) {
        let set = reopenableTabs.filter { $0 == closedTab || ($0.together != nil && $0.together == closedTab.together) }
        if set.count > 1 { undoClose(set) } else { reopen(closedTab) }
    }

    func reopen(_ closedTab: ClosedTab) {
        closedTabs.forget(closedTab)
        if closedTab.workspace != workspaceId { show(workspace: closedTab.workspace) }
        editor?.reopen(closedTab)
    }

    /// Keeps the closed tabs of `worktree`, which is going with its last tab and takes its sessions' records with it.
    /// When `next` has the same folder, the sessions closed by hand move to `next`, where ⇧⌘T finds them. When
    /// `worktree` has a folder of its own, that folder goes too and nothing could resume there. Returns false (said on
    /// a banner) when a session couldn't move; then `worktree` must stay, or that session's record goes with it.
    func keepClosedTabs(of worktree: Worktree, on next: Worktree) async -> Bool {
        if worktree.path == next.path {
            for closedTab in closedTabs.all
            where closedTab.workspace == worktree.id && TabURI.scheme(closedTab.uri) == "session" {
                let sid = TabURI.body(closedTab.uri)
                if workspaceId == next.id { editor?.closed.insert(sid) }   // it may still be ending, so no tab there
                let moved = await app.tryCall(SessionMove(id: sid, worktreeId: next.id))
                // A record already gone has nothing left to keep.
                if moved.value == nil, app.session(sid) != nil {
                    if let error = moved.error { Banner.show(error, style: .error) }
                    return false
                }
            }
        }
        closedTabs.move(from: worktree.id, to: next.id)
        return true
    }
}

/// File › Recently Closed, made as it opens.
@MainActor
@_spi(Window) public final class RecentlyClosedMenu: NSObject, NSMenuDelegate {
    private static let shown = 10
    private let app: AppModel
    package init(app: AppModel) { self.app = app }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let list = app.workbench.reopenableTabs.prefix(Self.shown)
        guard !list.isEmpty else {
            menu.addItem(withTitle: String(localized: "None"), action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        for closedTab in list {
            let place = [app.worktree(closedTab.workspace)?.displayName, shortAgo(closedTab.at)].compactMap { $0 }
                .joined(
                    separator: " · ")
            menu.add("\(closedTab.title) — \(place)") { [app] in app.workbench.reopen(closedTab) }.show(
                .symbol(Self.symbol(closedTab.uri)))
        }
    }

    private static func symbol(_ uri: String) -> String {
        switch TabURI.scheme(uri) {
        case "session": "terminal"
        case "file": "doc"
        case "http", "https": "safari"
        default: "doc.text"
        }
    }
}
