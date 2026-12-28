import Agents
import Core
import Foundation

// An agent the user typed into a terminal (`claude` at the prompt). The terminal's session is that agent's chat while
// it runs, and the terminal again after. Kelp's shell integration has the agent's command run `kelp __agent`
// (Resources/kelp-shell.*), which asks here how to start it and then becomes it.
// Limit: an agent started by its path, by a script, over ssh or in tmux isn't recognized. It says what it does through
// OSC 7501, if it can, and its terminal stays one.

/// What taking a terminal for a typed agent's chat needs: the running sessions, how an agent starts, and who hears that
/// it ended (`left`).
struct TypedAgents: Sendable {
    let setup: SessionSetup, live: SessionTable, clients: Clients, left: @Sendable (Session) -> Void
}

extension SessionTyped: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: id) }
    func handle(_ agents: TypedAgents, conn: Int) throws -> Start? {
        guard let ls = agents.live[id], let pid = agents.clients.connection(conn)?.peerPID,
            LiveSession.runs(pid, in: ls.pty.pid)
        else { throw RPCError.refused("An agent typed into a terminal is started by that terminal's shell.") }
        return try agents.start(command, args, as: pid, in: ls)
    }
}

extension TypedAgents {
    /// Makes the terminal `ls` the chat of the agent that `pid` is about to become. It runs as typed, on the terminal's
    /// own account, provider and model, so Settings › Agents' variables and arguments stay out; Kelp adds its hooks,
    /// servers and skills. Returns nil when the command opens no chat, or the terminal has an agent already (a second
    /// one, with the first stopped by ⌃Z).
    func start(_ command: String, _ args: [String], as pid: pid_t, in ls: LiveSession) throws -> SessionTyped.Start? {
        let terminal = ls.snapshot, known = AgentManifest.load(dir: Paths.agents(in: setup.root))
        let named = known.filter { $0.typedName == command }
        func preset(_ id: String) -> AgentManifest? { AgentManifest.presets.first { $0.id == id } }
        guard terminal.isTerminal, var manifest = named.first(where: { preset($0.id) != nil }) ?? named.first,
            manifest.opensChat(args)
        else { return nil }
        manifest.env = preset(manifest.id)?.env ?? [:]
        // Settings of the user's own replace Kelp's, and its hooks with them.
        if case .settingsFlag(let flag)? = manifest.hooks,
            args.contains(where: { $0 == flag || $0.hasPrefix(flag + "=") })
        {
            manifest.hooks = nil
        }
        // A config folder the terminal's variables name is where a wake finds the conversation.
        let home = AgentHome.variable(manifest.id).map { Subprocess.environment(pid, keys: [$0]) } ?? [:]
        let own = (terminal.env ?? [:]).merging(home) { $1 }
        var chat = terminal.typing(
            agent: manifest.id, cwd: PTY.folder(of: pid) ?? terminal.cwd, env: own.isEmpty ? nil : own, pid: pid)
        let line = manifest.typed(args, id: UUID().uuidString.lowercased())
        let kelps = Array(try setup.equipped([manifest.command], &manifest, &chat, fresh: true).dropFirst())
        chat.argv = [manifest.command] + kelps + line.again
        chat.command = chat.argv.joined(separator: " ")
        var env = setup.hookedEnv(manifest, chat, secrets: false)
        if manifest.id == Session.codexAgent {
            env.merge(setup.codexEnvironment(worktreeId: chat.worktreeId)) { theirs, _ in theirs }
        }
        let theirs = Subprocess.environment(pid, keys: Set(env.keys))   // what the terminal has wins
        let hooks = setup.codexHooksOn(manifest, argv: chat.argv, cwd: chat.cwd) ? CodexHooks.args : []
        let live = setup.liveManifest(
            manifest, cwd: chat.cwd, worktreeId: chat.worktreeId, env: env.merging(theirs) { $1 },
            argv: chat.argv + hooks)
        guard ls.turn(into: live, { [chat] in $0.isTerminal ? chat : nil }) else { return nil }
        watch(ls)
        // Pi is handed the project's copies of Kelp's skills, as in `SessionSetup.launchArgv`; the record keeps Kelp's.
        let skills = manifest.pluginDirFlag == "--skill" ? setup.withProjectCopies(kelps, cwd: chat.cwd) : kelps
        return .init(
            args: hooks + setup.extensionArgs(manifest) + skills + line.run, env: env.filter { theirs[$0.key] == nil })
    }

    /// Follows the agent typed into `ls`, if one was, to its end. Its process tells, not the prompt's mark, which also
    /// comes when ⌃Z stops it.
    func watch(_ ls: LiveSession) {
        guard let pid = ls.snapshot.typed?.pid else { return }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        source.setEventHandler {
            source.cancel()
            ended(ls, pid)
        }
        source.activate()
        // Gone before the watch began, it isn't seen ending.
        if kill(pid, 0) != 0, errno == ESRCH {
            source.cancel()
            ended(ls, pid)
        }
    }

    /// The agent typed into `ls` ended: the session is its terminal again, with nothing the agent was still to be told.
    private func ended(_ ls: LiveSession, _ pid: pid_t) {
        let shell = Log.session.attempt("reading the shell") { try setup.manifest(Session.shellAgent, command: nil) }
        guard let shell, ls.turn(into: shell, { $0.typed?.pid == pid ? $0.afterTyped : nil }) else { return }
        left(ls.snapshot)
    }
}

extension LiveSession {
    var limitScreen: AgentManifest.LimitScreen? { state.withLock { $0.limitScreen } }

    /// Puts another program in front of the same terminal, with the record `next` makes of the one now. Returns false,
    /// with nothing changed, when it makes none, or when the session is stopping or going over to another kelpd (which
    /// looks again, `adopt`).
    func turn(into manifest: AgentManifest, _ next: @Sendable (Session) -> Session?) -> Bool {
        state.withLock { st in
            guard !st.final, !st.letGo, !st.ended, var record = next(st.record) else { return false }
            record.revision = st.record.revision
            st = st.turned(into: record, manifest, callbacks)
            emit(st.record)
            return true
        }
    }
}

extension LiveSession.State {
    /// The state with another program in front: a new one, but for what belongs to the terminal (its history, who
    /// watches it, its shell's marks). What waited to be typed goes, as it was meant for the program before.
    func turned(into record: Session, _ manifest: AgentManifest, _ callbacks: LiveSession.Callbacks) -> Self {
        var next = Self(record: record, manifest: manifest, logSize: logSize, callbacks: callbacks, trail: trail)
        (next.ring, next.ringModes, next.utf8Carry, next.lastOutputAt) = (ring, ringModes, utf8Carry, lastOutputAt)
        (next.attached, next.inputs, next.inputsInFlight) = (attached, inputs, inputsInFlight)
        (next.marksTag, next.resumeToken, next.marksCarry) = (marksTag, resumeToken, marksCarry)
        (next.shellFolder, next.redrawUntil, next.kept.pasteMode) = (shellFolder, redrawUntil, kept.pasteMode)
        // A hook of the last agent's, still on its way, is late.
        next.newestHook = ProcessInfo.processInfo.systemUptime
        next.newestSaid = next.newestHook
        next.trail.add("\(self.record.agent ?? Session.shellAgent) → \(record.agent ?? Session.shellAgent)")
        next.nameAfterShell()
        return next
    }
}
