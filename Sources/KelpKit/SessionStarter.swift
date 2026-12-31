import AppKit
import Core
import WorkbenchKit

/// Starts agents and terminals in a workspace's editor area, each in a tab there. It asks the daemon for the session at
/// the size its terminal will have, then shows the tab in front of you or beside what you're doing. Built-ins get a
/// starter for the workspace on screen (`Workbench.starter`), never the editor area itself.
@MainActor
package struct SessionStarter {
    let area: EditorArea
    private var app: AppModel { area.app }
    private var workspaceId: String { area.workspaceId }

    /// Starts an agent. With `draft`, the prompt is typed in for the user to send, not sent. `pasted` is said of one
    /// the user wrote (`SessionCreate.pasted`). `env` and `args` go on top of the agent's own (an extension's `session`
    /// action).
    package func newAgent(
        _ agent: String? = nil, prompt: String? = nil, pasted: [String]? = nil, draft: Bool = false,
        split: SplitDirection? = nil, focus: Bool = true, model: String? = nil, env: [String: String]? = nil,
        args: [String]? = nil, created: ((Session) -> Void)? = nil
    ) {
        var create = SessionCreate(
            worktreeId: workspaceId, agent: agent ?? app.catalog.defaultAgent(in: area.worktree),
            model: model?.isEmpty == false ? model : nil, prompt: prompt?.isEmpty == false ? prompt : nil,
            draft: draft ? true : nil)
        (create.env, create.args, create.pasted) = (env, args, pasted)
        createSession(create, split: split, focus: focus, created: created)
    }
    /// Starts what the empty workspace's page asks for, and returns whether it did.
    func start(_ order: StartOrder) async -> Bool {
        await opened(ready(order.create(in: workspaceId), split: nil, focus: true), split: nil) { [app] in
            order.give(to: $0, app)
        }
    }
    /// Opens a terminal (⌘T, "+"), in the folder of the focused terminal's shell (`terminalHere`).
    package func newTerminal(split: SplitDirection? = nil, focus: Bool = true) {
        createSession(terminalHere, split: split, focus: focus)
    }
    /// A new terminal beside the focused pane. With no direction it goes along the pane's long side (⌘D): below in a
    /// pane taller than it is wide, else to the right. Measured in points, as the eye sees the pane, not in cells.
    func splitTerminal(_ direction: SplitDirection?) {
        guard let pane = area.layout.focusedGroup, pane.selectedTab != nil else { return newTerminal() }
        let size = area.groupViews[pane.id]?.bounds.size ?? .zero
        area.arrangedByHand()   // The new session can reach the workspace before the launch reply.
        createSession(terminalHere, split: direction ?? (size.height > size.width ? .down : .right), beside: pane.id)
    }
    /// A new terminal. Opened while a terminal is in front, it starts in the folder that one's shell is in, when the
    /// daemon finds it inside the workspace (`SessionCreate.cwdOf`); else at the workspace's root.
    var terminalHere: SessionCreate {
        var create = SessionCreate(worktreeId: workspaceId, agent: Session.shellAgent)
        if let uri = area.layout.focusedGroup?.selectedTab?.uri, TabURI.scheme(uri) == "session",
            app.session(TabURI.body(uri))?.isTerminal == true
        {
            create.cwdOf = TabURI.body(uri)
        }
        return create
    }
    /// Opens a terminal attached to tmux session `name`, which is started if tmux has none. If a tab is already
    /// attached to it, that tab is shown instead.
    func newTmux(_ name: String, split: SplitDirection? = nil, focus: Bool = true) {
        let name = Tmux.name(name)
        if let session = app.sessions.first(where: {
            $0.worktreeId == workspaceId && $0.status != .exited && Tmux.session($0.argv) == name
        }) {
            show(TabURI.session(session.id), split: split, focus: focus)
            return
        }
        createSession(SessionCreate(worktreeId: workspaceId, tmux: name), split: split, focus: focus)
    }
    /// Runs a command in a tab here. `cwd` runs it in another folder (a remote project's command runs on its host).
    /// `env` goes on top of what the tab gets anyway. `created` receives the new session.
    package func run(
        command: String?, title: String? = nil, cwd: String? = nil, env: [String: String]? = nil,
        split: SplitDirection? = nil, focus: Bool = true, created: ((Session) -> Void)? = nil
    ) {
        guard let command, !command.isEmpty else {   // a `terminal:` link: at the workspace's root
            createSession(SessionCreate(worktreeId: workspaceId, agent: Session.shellAgent), split: split, focus: focus)
            return
        }
        var create = SessionCreate(cwd: cwd, worktreeId: workspaceId, command: command, title: title)
        create.env = env
        createSession(create, split: split, focus: focus, created: created)
    }

    /// Starts a new shell in the tab `old` left behind. When `old` was attached to tmux, the shell attaches again.
    func newShell(like old: Session, inTabOf uri: String) {
        let create = sized(
            SessionCreate(
                cwd: old.cwd, worktreeId: workspaceId, agent: Session.shellAgent, tmux: Tmux.session(old.argv)))
        let app = app, area = area
        Task {
            guard let shell = await app.call(create) else { return }
            app.upsert(shell)
            area.replace(uri, with: TabURI.session(shell.id))
        }
    }

    /// Shows the tab in front of you, or with `focus` false (an agent or a script asked), beside what you're doing.
    private func show(_ uri: String, split: SplitDirection?, focus: Bool) {
        if focus { area.open(uri, split: split) } else { area.showAside(uri, split: split) }
    }

    private func createSession(
        _ create: SessionCreate, split: SplitDirection?, focus: Bool = true, beside pane: String? = nil,
        created: ((Session) -> Void)? = nil
    ) {
        let create = ready(create, split: split, focus: focus)
        Task { await opened(create, split: split, focus: focus, beside: pane, created: created) }
    }

    /// Returns `create` with its size and its profile, and brings the chats in sight, where it will show.
    private func ready(_ create: SessionCreate, split: SplitDirection?, focus: Bool) -> SessionCreate {
        var create = sized(create, split: split)
        if create.kelpProfile == nil { create.kelpProfile = app.arrangement.chatProfile(in: create.worktreeId) }
        if focus { app.workbench.showChats(of: workspaceId) }
        return create
    }

    /// Starts the session and shows its tab. False when it didn't start.
    @discardableResult private func opened(
        _ create: SessionCreate, split: SplitDirection?, focus: Bool = true, beside pane: String? = nil,
        created: ((Session) -> Void)? = nil
    ) async -> Bool {
        guard let session = await app.call(create) else { return false }
        app.upsert(session)
        created?(session)
        let uri = TabURI.session(session.id)
        if let pane { area.open(uri, split: split, beside: pane) } else { show(uri, split: split, focus: focus) }
        return true
    }

    /// Returns `create` set to the size its terminal will have. `split` says it opens in a new pane beside or below.
    func sized<M: StartsSized>(_ create: M, split: SplitDirection? = nil) -> M {
        var create = create
        if let (cols, rows) = terminalSize(split: split) {
            create.cols = cols
            create.rows = rows
        }
        return create
    }

    /// Returns the size the new terminal will have, so the shell's first screen isn't drawn for another width (which
    /// leaves zsh's stray "%" line, or an agent's banner wrapped twice). A split gets half the room, and a guess on the
    /// small side only leaves spare room.
    private func terminalSize(split: SplitDirection?) -> (Int, Int)? {
        guard
            let grid = area.focusedContent?.terminalGrid ?? area.contents.values.lazy.compactMap(\.terminalGrid).first
                ?? app.workbench.terminalGrid
        else { return nil }
        switch split {
        case .right?: return (max(20, grid.cols / 2 - 1), grid.rows)
        case .down?: return (grid.cols, max(5, grid.rows / 2 - 1))
        case nil: return (grid.cols, grid.rows)
        }
    }
}

extension EditorArea {
    /// The starter for agents and terminals in this area.
    var starter: SessionStarter { SessionStarter(area: self) }
}

extension StartOrder {
    func create(in workspace: String) -> SessionCreate {
        var create = SessionCreate(worktreeId: workspace, agent: agent, model: model, prompt: prompt)
        (create.effort, create.mode, create.pasted) = (effort, mode, pasted)
        return create
    }
    /// Lets the chat's agent read the chats its first message names.
    @MainActor func give(to chat: Session, _ app: AppModel) {
        for id in given { Task { await app.call(SessionGive(id: id, to: chat.id)) } }
    }
}
