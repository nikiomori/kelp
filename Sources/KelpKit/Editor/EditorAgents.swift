import AppKit
import Core
import WorkbenchKit

extension Workbench {
    /// Whether an agent ran this command in a tab and it ended well (code 0): nothing is left to do there. A command
    /// from one of your own terminals isn't an agent's, and one you moved to a tab (`openInTab`) is yours.
    func isAgentsDoneCommand(_ session: Session) -> Bool {
        guard session.agent == Session.customAgent, session.status == .exited, session.exitCode == 0,
            let origin = session.origin, app.session(origin)?.isTerminal != true
        else { return false }
        return !app.uiState.strings(Session.inTabKey).contains(session.id)
    }
}

/// How the editor area follows the sessions: it opens tabs for sessions started elsewhere, removes tabs of sessions
/// that ended, and puts a restarted session in its old tab.
extension EditorArea {
    /// The sessions whose news can change what's here: the workspace's, and those the tabs are of or came from. Dozens
    /// of agents may be at work elsewhere.
    func followed(_ sessions: [Session]) -> [Session] {
        let named = Set(layout.allTabs.flatMap { [TabURI.body($0.uri)] + ($0.by ?? []) })
        return sessions.filter { $0.worktreeId == workspaceId || named.contains($0.id) }
    }

    /// Runs when the daemon's state changed. Sessions started elsewhere (CLI, agents, scripts) get a tab, and the tabs
    /// of deleted sessions go.
    func reconcile() {
        let mine = app.sessions.filter { $0.worktreeId == workspaceId }
        let known = Set(app.sessions.map(\.id)), attended = Set(attendedSessions)
        var changed = false, movedOut = false, moved: [String: [String]] = [:]
        for tab in layout.allTabs where TabURI.scheme(tab.uri) == "session" {
            let sid = TabURI.body(tab.uri)
            let session = app.session(sid)
            // Moved to another workspace, so its tab goes; a chore's chat, which opens where you are, stays.
            if let other = session?.worktreeId, other != workspaceId, !app.choreGroups.contains(other) {
                moved[other, default: []] += layout.pages(of: sid).map(\.id)
                contents[tab.id] = nil
                layout.remove(tab.id)
                changed = true
                movedOut = true
                continue
            }
            // An agent's command that ended well out of your sight takes its tab along: an agent's builds would pile up
            // otherwise. The one you look at stays, as does one opened after it ended; ⇧⌘T brings back what it printed.
            if let session, running.contains(sid), !attended.contains(sid), !app.restarting.contains(sid),
                app.workbench.isAgentsDoneCommand(session)
            {
                rememberClosing(tab.id)
                contents[tab.id] = nil
                layout.remove(tab.id)
                changed = true
                continue
            }
            // A session that ended while Kelp was closed (or was deleted) has nothing to show, unless it offers Run
            // Again (`Session.runAgain`: what Kelp's going down cut short). One that ends now keeps its tab, which
            // offers Restart. A lost connection keeps its tab too, because its agent still runs on the host; Reconnect
            // reaches it, and closing the tab ends it.
            if !known.contains(sid)
                || (!reconciledOnce && session?.status == .exited && session?.connectionLost != true
                    && session?.runAgain == nil)
            {
                for page in layout.pages(of: sid) {
                    contents[page.id] = nil
                    layout.remove(page.id)
                }
                contents[tab.id] = nil
                layout.remove(tab.id)
                changed = true
            }
        }
        for (other, pages) in moved { app.workbench.editors?.hand(pages, from: workspaceId, to: other) }
        // One whose connection dropped still runs on its server. What ran before this area was made, the panes tell.
        let ran = reconciledOnce ? running : Set(layout.alone.map { TabURI.body($0.uri) })
        running = Set(mine.filter { $0.status != .exited || $0.connectionLost && ran.contains($0.id) }.map(\.id))
        if layout.allTabs.isEmpty, layout.root != nil {
            let manual = layout.manual
            layout = WorkspaceLayout()
            layout.manual = manual
            changed = true
        }
        if movedOut, layout.allTabs.isEmpty { WorkspaceActions(app).emptied(workspaceId) }
        let shown = Set(layout.allTabs.filter { TabURI.scheme($0.uri) == "session" }.map { TabURI.body($0.uri) })
        closed = closed.filter { app.session($0).map { $0.status != .exited } ?? false }
        for session in mine
        where session.status != .exited && !shown.contains(session.id) && !closed.contains(session.id)
            && !app.workbench.isHidden(session.id)
        {
            layout.add(TabURI.session(session.id), select: false)
            changed = true
        }
        reconciledOnce = true
        if arrange() { changed = true }   // when an agent started, paused, woke or ended, the panes follow
        if changed || (start == nil && layout.paneTabs.isEmpty) || view.subviews.isEmpty {
            // Rebuilding the panes takes the keys from the terminal being typed in, so give them back to the focused
            // tab.
            let typing = (view.window?.firstResponder as? NSView)?.isDescendant(of: view) == true
            render()
            if typing { focusSelected() }
        } else {
            for gid in layout.root?.sessions ?? [] { refreshGroup(gid) }
        }
    }

    /// Shows `new` in the tab that showed `old`, in the same place (a restarted session, a new file saved under a
    /// name). Pass `focus: false` for a workspace that isn't on screen.
    func replace(_ old: String, with new: String, focus: Bool = true) {
        let dup = layout.tab(uri: new)
        guard let tab = layout.replace(old, with: new) else {
            open(new, focus: focus)
            return
        }
        contents[tab.id] = nil
        if let dup { contents[dup.id] = nil }
        render()
        select(tab.id, focus: focus)
    }

    /// Follow Edits: shows `uri` beside the tab of `owner` and leaves the keys where they are. The file takes the place
    /// of `last`, the file shown before for the same agent, while that one is open and unedited, so following leaves
    /// one tab rather than one tab per file.
    func showBeside(_ uri: String, of owner: String, replacing last: String?) {
        let typing = (view.window?.firstResponder as? NSView)?.isDescendant(of: view) == true
        let keep = layout.focused
        staying = layout.focusedGroup?.selectedTab?.id
        defer { staying = nil }
        if let last, last != uri, layout.tab(uri: uri) == nil, let tab = layout.tab(uri: last),
            contents[tab.id]?.isEdited != true
        {
            replace(last, with: uri, focus: false)
        } else if layout.tab(uri: uri) == nil, let mine = layout.tab(uri: owner), let gid = layout.group(of: mine.id) {
            let target = layout.groups.keys.sorted().first { $0 != gid } ?? layout.newGroup(beside: gid, vertical: true)
            layout.add(uri, to: target)
        } else {
            showAside(uri)   // already open, so it is brought forward where it is
            return
        }
        layout.focused = keep
        arrange()   // with agents side by side, files go to the pane the agents share
        render()
        if typing { focusSelected() }
    }

    func focus(session sid: String) {
        if let tab = layout.tab(uri: TabURI.session(sid)) { select(tab.id) } else { open(TabURI.session(sid)) }
    }

    /// The group with agent `sid`'s tab in front, if one has: a file dropped on the agent's sidebar row lands there.
    func front(session sid: String) -> GroupView? {
        guard let tab = layout.tab(uri: TabURI.session(sid)), let gid = layout.group(of: tab.id),
            layout.groups[gid]?.selectedTab?.id == tab.id
        else { return nil }
        return groupViews[gid]
    }
}
