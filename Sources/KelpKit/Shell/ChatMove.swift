// Moving a chat to another group, from its row's menu or by dragging the row: what goes with it, and where it can go.
import Core
import WorkbenchKit

/// One chat on its way to another group, with what it brings: its helpers and the terminals they started, and the tabs
/// they opened. What the user opened stays.
struct ChatMove: Equatable {
    let chat: String, from: String
    /// The sessions that go, the chat first.
    var sessions: [String]
    /// The tabs that go, by id, the chat's own first.
    var tabs: [String]

    /// The moves of `chats` to the group `to`. A chat already there has none.
    @MainActor static func plan(_ chats: [String], to: String, in app: AppModel) -> [ChatMove] {
        let family = ChatTabs(app: app)
        /// Whether `session` is `chat`, or an agent it started, all the way down.
        func descends(_ session: Session?, from chat: String) -> Bool {
            var next = session, seen: Set<String> = []
            while let now = next, seen.insert(now.id).inserted {
                if now.id == chat { return true }
                next = now.parent.flatMap(app.session)
            }
            return false
        }
        let moving = Set(chats.map(family.chat(of:)))
        var taken: Set<String> = []
        return chats.compactMap { chat in
            guard let from = app.session(chat)?.worktreeId, from != to else { return nil }
            // An agent that only outlives the one that asked for it (`origin`) is a chat of its own, and stays.
            let along = app.sessions.filter { session in
                guard session.worktreeId == from, session.id != chat else { return false }
                if session.isAgent { return descends(session, from: chat) }
                return [session.startedBy, session.origin].contains { descends($0.flatMap(app.session), from: chat) }
            }
            let sessions = ([chat] + along.map(\.id)).filter { taken.insert($0).inserted }
            let drivers = ChatTabs.drivers(in: from, app), layout = app.workbench.layouts[from]
            let tabs = layout.allTabs.filter { tab in
                if TabURI.scheme(tab.uri) == "session" { return sessions.contains(TabURI.body(tab.uri)) }
                let openers = Set(family.openers(tab, driven: drivers))
                let staying = openers.subtracting(moving).contains { other in
                    app.session(other).map { $0.worktreeId == from && $0.status != .exited } == true
                }
                return openers.contains(family.chat(of: chat)) && !staying && taken.insert(tab.id).inserted
            }
            let own = tabs.filter { $0.uri == TabURI.session(chat) }
            return ChatMove(
                chat: chat, from: from, sessions: sessions, tabs: (own + tabs.filter { !own.contains($0) }).map(\.id))
        }
    }
}

extension WorkspaceActions {
    /// The groups a chat can move to: the others on its project's folder, the project's own screen first. A group on a
    /// branch has other files, and a running agent keeps its folder; a chat of no project has no groups.
    @_spi(Window) public func places(for chat: String) -> [Worktree] {
        guard let worktree = app.worktree(app.session(chat)?.worktreeId), let repo = app.repo(worktree.repoId),
            worktree.path == repo.path, !NoProject.holds(repo)
        else { return [] }
        let own = mainWorkspace(of: repo, among: app.openWorkspaces)?.id
        let groups = app.workspaces(of: repo).filter { $0.path == repo.path && $0.id != worktree.id }
        return groups.filter { $0.id == own } + groups.filter { $0.id != own }
    }

    /// Moves chats to the group `id` with what they opened (`ChatMove`), agents running. The screen goes along only
    /// when it showed one of them.
    @_spi(Window) public func move(_ chats: [String], to id: String) async {
        let moves = ChatMove.plan(chats, to: id, in: app), editors = app.workbench.editors
        let followed = moves.first { isInFront($0) }?.chat
        // Everything changes place at once, before the daemon answers: moved one by one, a helper would get a row of
        // its own for a moment, on each side.
        let sessions = moves.flatMap(\.sessions)
        for sid in sessions { app.moving[sid] = id }
        defer { for sid in sessions { app.moving[sid] = nil } }
        place(sessions, on: id)
        for move in moves { editors?.hand(move.tabs, from: move.from, to: id) }
        if let followed { app.workbench.focus(session: followed) }
        for move in moves {
            for sid in move.sessions where await app.call(SessionMove(id: sid, worktreeId: id)) == nil {
                // Refused (the group just closed): it goes back, a chat with everything it brought.
                let whole = sid == move.chat, back = whole ? move.sessions : [sid]
                for sid in back { app.moving[sid] = nil }
                place(back, on: move.from)
                let tab = app.workbench.layouts[id].tab(uri: TabURI.session(sid))?.id
                editors?.hand(whole ? move.tabs : [tab].compactMap { $0 }, from: id, to: move.from)
                if whole, sid == followed { app.workbench.focus(session: sid) }
                if whole { break }
            }
        }
    }

    private func place(_ ids: [String], on worktree: String) {
        let ids = Set(ids)
        app.sessions = app.sessions.map { session in
            guard ids.contains(session.id) else { return session }
            var moved = session
            moved.worktreeId = worktree
            return moved
        }
    }

    /// Whether the chat's own tab is the one with the keys.
    private func isInFront(_ move: ChatMove) -> Bool {
        app.workbench.page == nil && app.workbench.workspaceId == move.from
            && app.workbench.focusedTab == TabURI.session(move.chat)
    }
}

extension EditorHost {
    /// Hands tabs from one group to another as they are: a file keeps its edits, a terminal stays attached, a page
    /// stays loaded. They go behind what the other group shows. A file open there too isn't doubled: the one with
    /// unsaved edits stays where it is.
    func hand(_ ids: [String], from: String, to: String) {
        var old = app.workbench.layouts[from], new = app.workbench.layouts[to]
        let source = area(from)
        var live: [(tab: TabRef, content: TabContent)] = []
        for id in ids {
            guard let tab = old.allTabs.first(where: { $0.id == id }) else { continue }
            let content = source?.contents[id]
            let double = new.fileTab(sameFileAs: tab.uri, real: EditorArea.realPath) != nil
            if double, content?.isEdited == true { continue }
            let small = old.isSmall(id)
            old.remove(id)
            guard !double else {
                source?.contents[id] = nil
                continue
            }
            if small { new.keepSmall(tab) } else { new.take(tab) }
            if let content { live.append((tab, content)) }
        }
        guard old != app.workbench.layouts[from] else { return }
        // A group not loaded is loaded for what can't be let go of; the rest is built when the group shows, and a page
        // wakes there as it was.
        let mustLoad = live.contains { $0.content.isEdited || ($0.content as? SleepingTab)?.staysAwake == true }
        let target = mustLoad ? loadedBehind(to) : area(to)
        for (tab, content) in live {
            if target == nil, let page = content as? SleepingTab { source?.sleep(page) }
            source?.contents[tab.id] = nil
        }
        draw(old, in: source, of: from)
        if let target { for (tab, content) in live { _ = target.content(tab, made: content) } }
        draw(new, in: target, of: to)
        if old.allTabs.isEmpty { WorkspaceActions(app).emptied(from) }
    }

    private func draw(_ layout: WorkspaceLayout, in area: EditorArea?, of id: String) {
        guard let area else { return app.workbench.layouts[id] = layout }
        area.layout = layout
        guard area.isViewLoaded else { return }   // it draws itself as it shows
        area.arrange()
        area.render()
    }
}
