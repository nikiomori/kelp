import Agents
import AppKit
import Core
import DesignKit
import WorkbenchKit

/// Session-level agent actions shared by tabs and the sidebar.
@MainActor
package struct AgentActions {
    let app: AppModel
    package init(_ app: AppModel) { self.app = app }

    @_spi(Window) public func rename(_ sid: String) {
        let cur = app.session(sid)?.title ?? ""
        Task {
            guard
                let title = await prompt(
                    String(localized: "Rename"),
                    String(localized: "Leave empty to name it from the task automatically."),
                    initial: cur)
            else { return }
            await app.call(SessionRename(id: sid, title: title))
        }
    }

    /// Runs the same command again in the same tab, and resumes the conversation when the agent supports it. With
    /// `runAgain`, a terminal starts again and runs what Kelp's going down ended in it (`Session.runAgain`).
    package func restart(_ sid: String, runAgain: Bool = false) {
        Task {
            guard app.restarting.insert(sid).inserted else { return }   // ignores a second click while it restarts
            defer { app.restarting.remove(sid) }   // the old session's tab is kept for the new one
            guard let session = await app.call(SessionRestart(id: sid, runAgain: runAgain ? true : nil)) else { return }
            app.sessions.removeAll { $0.id == sid }
            app.upsert(session)
            app.workbench.replace(session: sid, with: session.id, workspace: session.worktreeId)
        }
    }

    /// Holds a session whose tab is closing: the daemon keeps it running out of sight for a minute (`session.hold`),
    /// so Undo, ⇧⌘T and File › Recently Closed bring back the same process, and it leaves every list here at once.
    /// Returns false when the daemon couldn't, and then it must end as before.
    package func hold(_ sid: String) async -> Bool {
        guard app.session(sid) != nil, await app.call(SessionHold(id: sid)) != nil, let last = app.session(sid) else {
            return false
        }
        app.removed(session: sid)
        app.onHold[sid] = last
        return true
    }

    /// Brings back a session closed within the minute, and returns whether it came back running.
    func unhold(_ sid: String) async -> Bool {
        guard app.onHold[sid] != nil, let back = await app.quiet(SessionUnhold(id: sid)) ?? nil else { return false }
        app.onHold[sid] = nil
        app.upsert(back)
        return true
    }

    package func stop(_ ids: [String]) {
        let one = ids.count == 1
        let question = one ? String(localized: "Stop this agent?") : String(localized: "Stop \(ids.count) agents?")
        let detail =
            (one ? String(localized: "Its session ends") : String(localized: "Their sessions end"))
            + ". " + String(localized: "Conversations can be resumed from Session History.")
            + Session.childrenWords(of: ids, in: app.sessions)
        // The button says what it stops, and it is red because the action is destructive.
        let action = one ? String(localized: "Stop Agent") : String(localized: "Stop \(ids.count) Agents")
        Task {
            guard await confirm(question, detail: detail, action: action, destructive: true) else { return }
            for id in ids { await app.call(SessionKill(id: id)) }
        }
    }

    /// Adds the items a session's row offers wherever it shows outside its project's list (Activity). With `lastTurn`
    /// it builds the menu of the session's tab instead, which has Mute Notifications first, the changes of its last
    /// turn after Copy Context, Restart last, and no Stop.
    package func addSessionItems(to menu: NSMenu, _ sid: String, lastTurn: (@MainActor () -> Void)? = nil) {
        // The tab mutes what an agent's row mutes, and a terminal, which has no row of its own, is muted only here (a
        // watcher that notifies on every rebuild); its news still marks the tab and the workspace's row.
        if lastTurn != nil {
            Mutes.addItem(to: menu, [sid], in: app)
            menu.addItem(.separator())
        }
        if let bot = app.session(sid)?.bot {   // OpenBot names it, stops it and keeps its chat
            menu.add(String(localized: "Open in OpenBot")) { PreviewLinks.openInOpenBot(bot) }
            menu.add(String(localized: "Copy Link")) { copyLink(sid) }
            return
        }
        menu.add(String(localized: "Rename…")) { rename(sid) }
        if app.session(sid)?.isTerminal != true {   // a terminal has no conversation to copy or hand over
            menu.add(String(localized: "Hand Off to"), submenu: handoffMenu(sid))
            addFork(to: menu, sid)
            addMove(to: menu, sid)
            menu.add(String(localized: "Copy Link")) { copyLink(sid) }
            ChatSharing.of(app).addItem(to: menu, sid)
            addDocument(to: menu, sid)
            menu.add(String(localized: "Copy Context")) { copyContext(sid) }
            if let lastTurn { menu.add(String(localized: "Changes in Its Last Turn"), lastTurn) }
            if lastTurn != nil, AgentFollow.can(app, sid) {
                menu.add(String(localized: "Follow Edits")) { AgentFollow.of(app).toggle(sid) }.state =
                    AgentFollow.of(app).follows(sid) ? .on : .off
            }
        }
        guard lastTurn == nil else {
            menu.add(String(localized: "Restart")) { restart(sid) }
            return
        }
        menu.addItem(.separator())
        menu.add(String(localized: "Restart")) { restart(sid) }
        menu.add(String(localized: "Stop…")) { stop([sid]) }
    }

    /// Builds the "Hand Off to ▸ Codex" menu. A new agent in the same workspace gets what this one did (its
    /// conversation, or the terminal's text) as a brief typed into its prompt but not sent. ⌥ hands over the full
    /// transcript instead of the latest part.
    @_spi(Window) public func handoffMenu(_ sid: String) -> NSMenu {
        let menu = NSMenu()
        for agent in app.catalog.installed {
            menu.add(agent.name) { handoff(sid, to: agent.id, full: false) }.show(app.catalog.icon(agent.id))
            let full = menu.add(String(localized: "\(agent.name) — Full Transcript")) {
                handoff(sid, to: agent.id, full: true)
            }
            full.isAlternate = true
            full.keyEquivalentModifierMask = .option
            full.show(app.catalog.icon(agent.id))
        }
        return menu
    }

    /// Hands the session's work to `agent`. With `send`, the brief is sent straight away because nobody needs to read
    /// it first (an agent out of plan handing its work over).
    package func handoff(_ sid: String, to agent: String, full: Bool, send: Bool = false) {
        open(
            SessionHandoff(
                id: sid, agent: agent, full: full,
                prompt: SessionHandoff.goOn,
                draft: !send), split: .right)
    }

    /// Starts the chat `method` makes and opens its tab in its workspace.
    private func open<M: RPCMethod>(_ method: M, split: SplitDirection? = nil) where M.Result == Session {
        Task { await start(method, split: split) }
    }
    @discardableResult
    private func start<M: RPCMethod>(_ method: M, split: SplitDirection?) async -> Bool where M.Result == Session {
        guard let session = await app.call(method) else { return false }
        app.upsert(session)
        app.workbench.open(TabURI.session(session.id), split: split, workspace: session.worktreeId)
        return true
    }

    /// Adds "Fork Chat" for an agent that can fork. It opens a new chat beside this one that goes on from a copy of its
    /// conversation. Under it "Fork After" lists the chat's earlier turns, to go on from one of them instead.
    @_spi(Window) public func addFork(to menu: NSMenu, _ sid: String) {
        guard canFork(sid) else { return }
        menu.add(String(localized: "Fork Chat")) { fork(sid) }
        let turns = NSMenu(), item = menu.add(String(localized: "Fork After"), submenu: turns)
        item.isHidden = true   // until the chat turns out to have an earlier turn, which its file tells in a moment
        Task {
            guard let points = await app.quiet(SessionForkPoints(id: sid)), !points.isEmpty else { return }
            addForkPoints(points, to: turns, sid)
            item.isHidden = false
        }
    }

    /// Adds the last 20 turns a chat can be forked after, each named by the prompt that started it. An earlier one is
    /// forked under its answer.
    func addForkPoints(_ points: [SessionForkPoints.Point], to menu: NSMenu, _ sid: String) {
        let names = points.prefix(20).map {
            "“" + ($0.prompt.count > 48 ? $0.prompt.prefix(47) + "…" : $0.prompt) + "”"
        }
        let column = NSMenuItem.noteColumn(names)
        for (point, name) in zip(points, names) {
            let item = menu.add(name) {
                fork(sid, after: point.id)
            }
            if let at = point.at {
                let today = Calendar.current.isDateInToday(at)
                let when = at.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
                item.attributedTitle = NSMenuItem.titleWithNote(name, note: when, column: column)
            }
            item.toolTip = point.prompt
        }
    }

    /// Whether the chat's agent can fork. The menu's item and the File menu's command are both offered by it. On a
    /// server only Claude Code does, whose command makes the copy as it starts.
    package func canFork(_ sid: String) -> Bool {
        let session = app.session(sid)
        guard let agent = app.catalog.manifest(session?.agent), agent.forks else { return false }
        return agent.transcript == .claude || AgentCatalog.host(app.worktree(session?.worktreeId)) == nil
    }

    /// Adds "Continue On ▸ box". The chat goes on in a copy of its project on another machine (a server, or this Mac),
    /// in a branch worktree there with its commits and uncommitted changes, briefed as Hand Off does. The chat here
    /// pauses. The copies are the projects with the same name, and the daemon checks they share their first commit.
    @_spi(Window) public func addMove(to m: NSMenu, _ sid: String) {
        guard let worktree = app.worktree(app.session(sid)?.worktreeId), let mine = app.repo(worktree.repoId) else {
            return
        }
        let copies = app.repos.filter { $0.id != mine.id && $0.name == mine.name }
        guard !copies.isEmpty else { return }
        let menu = NSMenu()
        for repo in copies {
            let place = RemoteHost.of(repo.path)?.host ?? String(localized: "This Mac")
            menu.add(place) { move(sid, to: repo.id, place: place) }
        }
        m.add(String(localized: "Continue On"), submenu: menu)
    }

    func move(_ sid: String, to repoId: String, place: String) {
        Banner.show(String(localized: "Moving the chat to \(place)…"))
        open(SessionMoveAcross(id: sid, repoId: repoId))
    }

    /// Opens a chat that goes on from a copy of this one, whole or up to the turn `point` names (`SessionForkPoints`).
    package func fork(_ sid: String, after point: String? = nil) {
        if point != nil { Banner.show(String(localized: "Forking the chat…")) }   // the copy takes a moment
        open(SessionFork(id: sid, after: point), split: .right)
    }

    /// Opens a version the chat left (`EarlierChat`) as a chat of its own beside it.
    package func openEarlier(_ sid: String, _ conversation: String) {
        open(SessionFork(id: sid, earlier: conversation), split: .right)
    }

    /// Asks `prompt` in a new chat beside this one that knows what was said up to the turn `point` names, or nothing
    /// when that is nil. Returns whether it started.
    package func ask(_ prompt: String, forking sid: String, after point: String?) async -> Bool {
        Banner.show(String(localized: "Starting a new chat…"))
        let fork = SessionFork(id: sid, after: point, fromStart: point == nil ? true : nil, prompt: prompt)
        return await start(fork, split: .right)
    }

    /// Marks a chat unread by hand, so its row asks for a look again.
    @_spi(Window) public func markUnread(_ sid: String) { Task { await app.call(SessionMarkUnread(id: sid)) } }

    /// Adds Open as Markdown, which opens all that was said in the chat as a document beside it. As with Share…, an
    /// agent whose conversation Kelp can't read has none.
    @_spi(Window) public func addDocument(to menu: NSMenu, _ sid: String) {
        guard Session.readsTurns(of: app.session(sid)?.agent), let open = app.workbench.openDocument else { return }
        menu.add(String(localized: "Open as Markdown")) { open(sid) }
    }

    @_spi(Window) public func copyContext(_ sid: String) {
        Task {
            guard let context = await app.call(SessionContext(id: sid)) else { return }
            copyText(context)
            Banner.show(String(localized: "Context copied"))
        }
    }
}
