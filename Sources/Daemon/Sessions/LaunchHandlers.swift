import AgentData
import Agents
import Core
import Foundation
import GitKit
import Integrations

extension SessionCreate: Handled {
    static let agents = AgentAccess.acts
    /// The workspace is named here, not left to the walk, because a session made there would let an agent into it.
    /// Where it runs (`cwd`) wins over `worktreeId`, and is held to the workspace that holds it. An agent may not name
    /// a tmux session, because it would attach to one of the user's (`new-session -A`) and type in it as the agent.
    var fence: Fence {
        Fence(
            inWorkspace: worktreeId, writesInFolder: cwd,
            notForAgents: tmux != nil
                ? "An agent's terminals aren't tmux sessions: tmux sessions are the user's to attach."
                : pasted.map { _ in SessionSend.onlyTheirs })
    }
    func handle(_ sessions: Sessions) throws -> Session {
        if let bot = Bot.id(ofAgent: agent) { return try sessions.bots.open(bot, for: self, sessions) }
        // cwd wins when both are given (e.g. an agent building an extension, shown in the current workspace).
        var dir = cwd.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        if let worktreeId, dir == nil {
            let worktree = try sessions.store.worktree(named: worktreeId)
            // An agent with no project ("No Project"): a folder of its own for its task, not the shared one.
            let agentHere = tmux == nil && command == nil && !Session.isTerminal(agent)
            // A terminal opened from another starts where that one's shell is, if it's in the workspace.
            let shellIn = cwdOf.flatMap { sessions.existing($0)?.shellFolder }.flatMap {
                Paths.inside($0, worktree.path) ? $0 : nil
            }
            dir =
                agentHere && ScratchChats(root: sessions.root).holds(worktree.path)
                ? try ScratchChats(root: sessions.root).newChat() : shellIn ?? worktree.path
        }
        guard let dir else { throw RPCError.invalidParams("cwd or worktreeId required") }
        var launch = Sessions.Launch(self)
        launch.env = env.flatMap { $0.isEmpty ? nil : $0 }
        launch.pasted = pasted
        launch.mode = mode
        // Asked from inside a session, the parent asked for is that one, whatever id was sent (`Callers.caller`). A
        // background client has no session, so it names one it started (`AgentRules`).
        let asker = Sessions.asker.flatMap { $0.hasPrefix(Caller.client) ? nil : $0 }
        let asked = parent.map { asker ?? $0 }
        // What Agents Overview starts is an ordinary chat of its project, not a child that ends with it.
        let overview = try asker.flatMap { try sessions.store.session($0) }?.role == .overview
        launch.parent = overview ? nil : try sessions.parent(asked, of: self)
        launch.startedBy = try sessions.starter(asked, of: self)
        // A chat outside every project that an agent starts is in that agent's profile, as its own chats are.
        launch.kelpProfile = try kelpProfile ?? launch.parent.flatMap { try sessions.store.session($0) }?.kelpProfile
        guard role != .overview else {
            throw RPCError.invalidParams("Agents Overview's chat is started by `overview.send` alone.")
        }
        launch.role = role
        // A command's title is "swift build", not the program's "Custom". A prompt names the session itself, and its
        // fresh workspace and branch.
        if launch.title == nil, prompt == nil, let command { launch.title = CommandName.of(command) }
        if let tmux {   // a terminal running tmux: the record keeps the argv that attaches again (Tmux.session)
            let name = Tmux.name(tmux)
            guard !name.isEmpty else { throw RPCError.invalidParams("Name the tmux session.") }
            launch.argv = Tmux.argv(name)
            if launch.title == nil { launch.title = "tmux \(name)" }
        } else if command == nil, Session.isTerminal(agent),
            sessions.settings[SettingKeys.tmux]
        {
            // A terminal gets a tmux session of its own, which ends with it (Tmux.isOwn). On a host it runs the host's
            // login shell in tmux, as an agent does there, or just the shell when the host has no tmux.
            if sessions.remotes.of(dir) != nil {
                launch.onHostInTmux = true
            } else if LoginPath.find("tmux") != nil {
                launch.argv = Tmux.argv(Tmux.own())
            }
        }
        var manifest = try sessions.setup.manifest(
            tmux == nil ? agent : Session.shellAgent, command: tmux == nil ? command : nil)
        manifest.args += args ?? []
        let session = try sessions.spawn(cwd: dir, manifest: manifest, worktreeId: worktreeId, launch)
        if overview, let asker {
            sessions.existing(asker)?.state.withLock { $0.kept.turnRights.startedAgent() }
        }
        let byUser = sessions.store.agent(origin: Sessions.asker) == nil
        sessions.existing(session.id)?.begun(with: prompt, draft: draft, byUser: byUser)
        return session
    }
}

extension SessionRestart: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(actsOn: id) }   // it stops the session, and may brief it anew
    func handle(_ sessions: Sessions) throws -> Session {
        guard let stored = try sessions.store.session(id) else { throw RPCError.noSession(id) }
        let again = runAgain == true ? try Self.typedAgain(stored, root: sessions.root) : nil
        // The session comes back, so its children stay and its parent hears nothing. Only one restart runs at a time,
        // because a second one meanwhile would find the old record still there and start a second copy of the
        // conversation.
        guard sessions.reports.restarting(id, true) else {
            throw RPCError.invalidParams("It's restarting already: wait for its new tab.")
        }
        defer { sessions.reports.restarting(id, false) }
        // One copy of the conversation at a time: the resumed agent starts once the old one is gone (SIGKILL after 2
        // s). This runs under the session's wake lock, and a paused session is marked ended there, so a tab opening it
        // meanwhile can't wake a second copy. If the new session can't start, the old one still ends as Ended. The
        // record is read under the lock, as it is then (a rename just before is kept, in it and in the new session's
        // title).
        let old: Session = try sessions.wakeLocks.withLock(id) {
            if let ls = sessions.existing(id) {
                ls.keepOwed(in: sessions.store)   // from here on it may be gone from `live` at any moment
                Sessions.waitGone(ls.pty.terminate())
                ls.waitInOrder()   // its last changes are saved: a rename or a chat it was given just before
            } else {
                try sessions.store.update(Session.self, id) { if $0.status == .paused { $0.status = .exited } }
            }
            guard let session = try sessions.store.session(id) else { throw RPCError.noSession(id) }
            return session
        }
        do {
            let session = try start(after: old, sessions)
            if let again, let ls = sessions.existing(session.id) { ls.runAgain(again.lines, again.again) }
            return session
        } catch {
            sessions.restartFailed(id)
            throw error
        }
    }

    private func start(after old: Session, _ sessions: Sessions) throws -> Session {
        let manifest = try sessions.setup.manifest(old.agent, command: nil, fallbackArgv: old.argv)
        var launch = Sessions.Launch(self)
        // A conversation that goes on keeps its name; one started afresh gets a new one.
        launch.title = old.titleManual || (resume != false && !old.title.isEmpty) ? old.title : nil
        launch.titleIsAuto = !old.titleManual
        launch.parent = old.parent
        launch.startedBy = old.startedBy
        launch.origin = old.origin
        launch.role = old.role
        launch.env = old.env
        launch.kelpProfile = old.kelpProfile   // a chat outside every project stays in its profile
        if launch.profile == nil { launch.profile = old.profile }   // the same account unless told otherwise
        // When a remote agent is still running in its tmux session on the host, the new tab attaches to it (after a
        // dropped connection, that's all a restart is), so there's still one copy. Starting afresh ends it.
        if resume != false {
            launch.tmux = old.tmux
            launch.given = old.given   // its conversation still holds their links
            launch.was = ((old.was ?? []) + [old.id]).suffix(20)   // and others hold links to it
            launch.pages = try sessions.pagesUsed(by: old)
            launch.earlier = old.earlier
        }
        // The new session pins an id of its own, never the old one's.
        launch.argv = Self.withoutSessionId(
            resume != false ? sessions.setup.resumeArgv(old, manifest) : manifest.afresh(old.argv),
            flag: manifest.sessionIdFlag)
        try sessions.agentUsage.conversations.forgetHeard(old)
        let session = try sessions.spawn(cwd: old.cwd, manifest: manifest, worktreeId: old.worktreeId, launch)
        try sessions.passChildren(of: old.id, to: session.id)
        if resume != false { try sessions.store.keep(sessions.store.stoppedWords(of: old.id), for: session.id) }
        sessions.discard(old, keepTmux: old.tmux == nil || resume != false)   // its exit, still to come, doesn't save it again
        return session
    }

    /// argv without `--session-id <id>`: two sessions can't share an id (Claude Code refuses one already used).
    static func withoutSessionId(_ argv: [String], flag: String?) -> [String] {
        guard let flag, let index = argv.firstIndex(of: flag) else { return argv }
        var stripped = argv
        stripped.removeSubrange(index...min(index + 1, stripped.count - 1))
        return stripped
    }
}

extension SessionFork: Handled {
    func handle(_ sessions: Sessions) throws -> Session {
        guard let old = try sessions.store.session(id) else { throw RPCError.noSession(id) }
        let manifest = try sessions.setup.manifest(old.agent, command: nil, fallbackArgv: old.argv)
        var launch = Sessions.Launch()
        let whole = { try Self.argv(old, manifest, sessions) }
        let copy = ForkCopy(old: old, live: sessions.existing(id), manifest: manifest, setup: sessions.setup)
        if fromStart == true {
            guard manifest.forks else { throw RPCError.invalidParams("\(manifest.name)'s chats can't be forked.") }
            launch.argv = manifest.afresh(old.argv)   // named after what it is asked, as any new chat
        } else {
            let title = (old.title.isEmpty ? manifest.name : old.title) + " " + ForkPoints.mark
            if let earlier {
                let left = old.earlier?.contains { $0.conversation == earlier } == true
                guard left || sessions.asides.answered(earlier, of: id) else {
                    throw RPCError.invalidParams("The chat has no such earlier version.")
                }
                launch.argv =
                    copy.isOwn ? Self.argv(old, manifest, conversation: earlier) : try copy.opening(earlier)
            } else {
                launch.argv = try after.map { try copy.argv(after: $0, title: title, forking: whole) } ?? whole()
            }
            launch.title = title
        }
        launch.prompt = prompt
        launch.profile = old.profile   // the same account: its conversations are there
        launch.env = old.env   // the same server
        if fromStart != true { launch.pages = try sessions.pagesUsed(by: old) }
        launch.kelpProfile = old.kelpProfile
        if let cols, let rows, cols > 0, rows > 0 { (launch.cols, launch.rows) = (UInt16(cols), UInt16(rows)) }
        let copied = try sessions.spawn(cwd: old.cwd, manifest: manifest, worktreeId: old.worktreeId, launch)
        if fromStart != true { try sessions.store.keep(sessions.store.stoppedWords(of: id), for: copied.id) }
        sessions.existing(copied.id)?.begun(with: prompt, draft: false, byUser: true)
        return copied
    }

    /// The command that goes on from a copy of `conversation`, one the session was in before.
    static func argv(_ old: Session, _ manifest: AgentManifest, conversation: String) -> [String] {
        manifest.afresh(old.argv)
            + (manifest.transcript == .codex
                ? ["fork", conversation] : [manifest.resumeIdFlag ?? "--resume", conversation, "--fork-session"])
    }

    /// The command that resumes the session from a copy of its conversation. Claude Code's command pins one session id,
    /// and the copy may not reuse the old one (`following` pins the copy's id once the copy is made). Codex's thread id
    /// is the end of its rollout file's name.
    static func argv(_ old: Session, _ manifest: AgentManifest, _ sessions: Sessions) throws -> [String] {
        switch manifest.transcript {
        case .claude?:
            let resumed = SessionRestart.withoutSessionId(
                sessions.setup.resumeArgv(old, manifest), flag: manifest.sessionIdFlag)
            if let argv = manifest.forking(resumed) { return argv }
        case .codex?:
            let file = sessions.agentUsage.conversations.conversationFile(of: old, live: sessions.existing(old.id))
            if let id = file.map({ String($0.deletingPathExtension().lastPathComponent.suffix(36)) }),
                UUID(uuidString: id) != nil
            {
                return manifest.afresh(old.argv) + ["fork", id]
            }
        default:
            let copy = ForkCopy(
                old: old, live: sessions.existing(old.id), manifest: manifest, setup: sessions.setup)
            if let conversation = copy.conversation { return try copy.opening(conversation) }
        }
        throw RPCError.invalidParams("\(manifest.name) has no conversation to fork yet.")
    }
}

extension HistoryResume: Handled {
    func handle(_ sessions: Sessions) throws -> Session {
        guard let session else {
            throw RPCError.invalidParams("Say which conversation to resume (`session`): History lists them.")
        }
        let (cwd, wid) = try sessions.setup.resumePlace(session.cwd, worktreeId: worktreeId)
        guard FileManager.default.fileExists(atPath: cwd) else {
            throw RPCError.invalidParams("the session's folder no longer exists: \(cwd)")
        }
        var launch = Sessions.Launch(self)
        launch.title = session.title.isEmpty ? nil : session.title
        launch.titleIsAuto = true
        var manifest = try sessions.setup.manifest(session.agent.rawValue, command: nil)
        guard let flag = manifest.resumeIdFlag else {
            throw RPCError.invalidParams("\(manifest.name) can't go on with a conversation by its id")
        }
        manifest.args += [flag, session.id]
        return try sessions.spawn(cwd: cwd, manifest: manifest, worktreeId: wid, launch)
    }
}

extension SessionSetup {
    /// Where a conversation from History goes on: the folder of `worktreeId`, or else the folder it was in, on the
    /// workspace there. A chat with no project stays in its own folder (the agent finds its conversation by it), made
    /// again if it was swept away empty, and on the No Project row.
    func resumePlace(_ was: String, worktreeId: String?) throws -> (cwd: String, worktreeId: String?) {
        let scratch = ScratchChats(root: root)
        if scratch.isChat(was) {
            try FileManager.default.createDirectory(atPath: was, withIntermediateDirectories: true)
            return (was, try store.worktrees().first { scratch.holds($0.path) }?.id)
        }
        if let worktreeId, let worktree = try store.worktree(worktreeId) { return (worktree.path, worktreeId) }
        let real = URL(fileURLWithPath: was).resolvingSymlinksInPath().path
        return (
            was,
            try store.worktrees().first { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == real }?.id
        )
    }
}

extension RecipeRender: Handled {
    static let agents = AgentAccess.reads
    func handle(_ workspaces: Workspaces) throws -> String {
        let worktree = try workspaces.store.worktree(named: id)
        // the repo's own prompts only once trusted
        let cfg = workspaces.trustedConfig(try workspaces.store.repo(worktree.repoId)?.path ?? worktree.path)
        var all: [String: String] = [
            "branch": worktree.branch, "base": try workspaces.store.repo(worktree.repoId)?.baseBranch ?? "main"
        ]
        all.merge(vars ?? [:]) { $1 }
        if all["stagedPatch"] == nil {
            let stat = Log.session.attempt("git diff --cached --stat for a recipe") {
                try Git.run(["diff", "--cached", "--stat"], cwd: worktree.path, remotes: workspaces.remotes)
            }
            all["stagedPatch"] = String((stat ?? "").prefix(4000))
        }
        return Recipes.render(name, config: cfg, vars: all)
    }
}

/// Reads the versions of the agents on this Mac side by side, each through `offload`, and the newest one of each from
/// npm's registry where it publishes there, else from the page its manifest names.
extension AgentsVersions: AsyncHandled {
    static let agents = AgentAccess.reads
    func handle(_ sessions: Sessions) async throws -> [Item] {
        let manifests = AgentManifest.load(dir: Paths.agents(in: sessions.root))
        return await withTaskGroup(of: Item?.self) { group in
            for manifest in manifests {
                group.addTask {
                    try? await sessions.offloads.run { Self.read(manifest) }
                }
            }
            var out: [Item] = []
            for await item in group { if let item { out.append(item) } }
            return out
        }
    }

    /// One agent's versions, nil when it isn't on this Mac.
    static func read(_ manifest: AgentManifest, registry: String = "https://registry.npmjs.org") -> Item? {
        let path = Sessions.childPath   // the login shell's PATH: the first read waits for the shell
        guard let exe = LoginPath.find(manifest.command) else { return nil }
        return Item(
            id: manifest.id,
            version: Subprocess.printed([exe, "--version"], path: path, timeout: 4).flatMap(AgentManifest.semver),
            latest: newest(manifest, registry: registry, path: path))
    }

    /// The registry is asked without npm, because an agent from its own installer is often on a Mac that has none. npm
    /// is asked when that gave nothing: it knows the user's mirror and proxy.
    private static func newest(_ manifest: AgentManifest, registry: String, path: String) -> String? {
        func page(_ url: String) -> String? {
            Subprocess.printed(["/usr/bin/curl", "-fsSL", url], path: path, timeout: 8)
        }
        guard let package = manifest.npm else {
            return manifest.newestAt.flatMap(page).flatMap(AgentManifest.semver)
        }
        struct Release: Decodable { let version: String }
        if let printed = page("\(registry)/\(package)/latest"),
            let release = Log.session.attempt(
                "reading \(package) in npm's registry",
                { try JSONDecoder().decode(Release.self, from: Data(printed.utf8)) })
        {
            return AgentManifest.semver(release.version)
        }
        return LoginPath.find("npm").flatMap {
            Subprocess.printed([$0, "view", package, "version"], path: path, timeout: 8)
        }.flatMap(AgentManifest.semver)
    }
}

extension Methods {
    static let launchMethods: [any Answered.Type] = [
        SessionCreate.self, SessionTyped.self, SessionRestart.self, SessionFork.self, SessionHandoff.self,
        HistoryResume.self,
        RecipeRender.self, AgentsVersions.self, AgentsModels.self, TaskFromIssue.self, SessionMoveAcross.self,
        BotsRunRoutine.self
    ]
}
