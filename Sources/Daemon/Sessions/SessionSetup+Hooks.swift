import AgentData
import Agents
import Core
import Foundation
import os

/// An agent's hooks: Kelp's plugin dir and the environment that points the agent at it, which hooks this launch really
/// wired, and the trust question Kelp may answer.
extension SessionSetup {
    /// Kelp's plugin dir for an agent; its hooks file is this with ".json".
    func hooksDir(_ manifest: AgentManifest) -> URL { root.appendingPathComponent("hooks-\(manifest.id)") }

    /// Sets what `transport` needs in the environment. A variable the user set themselves stays theirs, and then the
    /// hooks aren't wired (`wiredHooks`). `.settingsFlag` goes on the command line instead (`spawn`).
    func wire(
        _ transport: HookTransport, _ manifest: AgentManifest, _ rec: Session, _ env: inout [String: String]
    ) {
        let dir = hooksDir(manifest), file = dir.appendingPathExtension("json")
        if let key = transport.env, env[key] != nil { return }
        do {
            switch transport {
            case .settingsFlag, .codexConfig: break
            case .pluginDir(let key):
                try Hooks.writePlugin(dir: dir)
                if manifest.id == "opencode", openCode2.runs(rec.argv) {
                    guard env[OpenCode2.cliConfig] == nil else { return }
                    env[OpenCode2.cliConfig] = OpenCode2.cliConfig(
                        plugin: Hooks.tuiPlugin(in: dir), config: OpenCode2.configDir(env))
                } else {
                    if manifest.id == "kilo" {
                        let config = ProcessInfo.processInfo.environment.merging(env) { $1 }["XDG_CONFIG_HOME"]
                        try Self.linkKiloInstructions(
                            into: dir,
                            config: config.map { URL(fileURLWithPath: $0) }
                                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config"))
                    }
                    env[key] = dir.path
                }
            case .settingsFile(let key, let base):
                try base.map { try Hooks.writeSettings(to: file, over: URL(fileURLWithPath: $0)) }
                    ?? Hooks.writeSettings(to: file)
                env[key] = file.path
            case .herdr:
                env["HERDR_SOCKET_PATH"] = socketPath
                env["HERDR_PANE_ID"] = rec.id
            }
        } catch {
            Log.session.error("\(manifest.id, privacy: .public)'s hooks weren't written, its screen is read: \(error)")
        }
    }

    /// The extension an agent started on this Mac loads (`AgentManifest.extensionFlag`). It is added at each start and
    /// isn't kept in the record, so a wake gets this kelpd's.
    func extensionArgs(_ manifest: AgentManifest) -> [String] {
        guard let flag = manifest.extensionFlag else { return [] }
        let file = hooksDir(manifest).appendingPathExtension("js")
        let written: Void? = Log.session.attempt("writing \(manifest.id)'s extension") {
            try Hooks.extensionJS.write(to: file, atomically: true, encoding: .utf8)
        }
        return written == nil ? [] : [flag, file.path]
    }

    /// Kilo looks for the global AGENTS.md only in KILO_CONFIG_DIR once that is set, so the person's own file
    /// (kilo/AGENTS.md in `config`) is linked in, and the link is removed when the file is gone.
    static func linkKiloInstructions(into dir: URL, config: URL) throws {
        let fm = FileManager.default
        let theirs = config.appendingPathComponent("kilo/AGENTS.md"), link = dir.appendingPathComponent("AGENTS.md")
        var info = stat()
        if lstat(link.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK { try fm.removeItem(at: link) }
        if fm.fileExists(atPath: theirs.path) { try fm.createSymbolicLink(at: link, withDestinationURL: theirs) }
    }

    /// The manifest the live session reads: with the hooks this launch wired, or with none.
    func liveManifest(
        _ manifest: AgentManifest, cwd: String, worktreeId: String?, env: [String: String], argv: [String]
    )
        -> AgentManifest
    {
        wiredHooks(trustAnswered(manifest, cwd: cwd, worktreeId: worktreeId, env: env), env: env, argv: argv)
    }

    /// Keeps the hooks only when this launch really wired them: not for a remote session (Kelp's files are on this
    /// Mac), nor when the user set the variable themselves, the file couldn't be written, or a custom command line left
    /// the flag out. Those sessions have their screen read instead. `argv` is the session's command line and, at a
    /// start, the one that runs (`launch`), as Codex's hooks are only there: asking Codex again here could get another
    /// answer than the launch did. A session taken over running may have started under a kelpd that gave it none.
    func wiredHooks(_ manifest: AgentManifest, env: [String: String], argv: [String])
        -> AgentManifest
    {
        let dir = hooksDir(manifest)
        let wired =
            switch manifest.hooks {
            case .settingsFlag(let flag)?: argv.contains { $0 == flag || $0.hasPrefix(flag + "=") }
            case .pluginDir(let key)?:
                env[key] == dir.path || env[OpenCode2.cliConfig]?.contains(Hooks.tuiPlugin(in: dir).path) == true
            case .settingsFile(let key, _)?: env[key] == dir.appendingPathExtension("json").path
            case .herdr?: env["HERDR_PANE_ID"] != nil
            case .codexConfig?: Set(CodexHooks.args).isSubset(of: argv)
            case nil: false
            }
        var out = manifest
        if !wired { out.hooks = nil }
        return out
    }

    /// Kelp answers the agent's "trust this folder?" only when that question is actually coming and the user already
    /// settled it. That means the agent doesn't trust the session's folder yet (otherwise it asks nothing, and an armed
    /// answer could only ever press a different menu) but does trust the project's main checkout. Anything else,
    /// including a repository it has never seen or one on a remote host, is the user's to answer.
    func trustAnswered(_ manifest: AgentManifest, cwd: String, worktreeId: String?, env: [String: String])
        -> AgentManifest
    {
        guard manifest.autoAnswers.contains(AgentManifest.trust) else { return manifest }
        var out = manifest
        out.autoAnswers.removeAll { $0 == AgentManifest.trust }
        // For a remote project the question is always the user's: it is decided before running any git (which would go
        // over ssh, under the session's wake lock, to a host that may not answer).
        guard remotes.of(cwd) == nil else { return out }
        // The project only counts for its own workspace's folder; any other cwd passed with its worktreeId is just a
        // folder. (A workspace on another branch of a trusted project is trusted the way Claude trusts a folder,
        // whatever is checked out in it.)
        var project: String?
        if let wid = worktreeId, let worktree = store.look("workspace \(wid)", { try $0.worktree(wid) }),
            let repo = store.look("project \(worktree.repoId)", { try $0.repo(worktree.repoId) }),
            Paths.inside(cwd, worktree.path),
            !AgentConfig.changed(worktree.path, base: repo.baseBranch, remotes: remotes)
        {
            project = repo.path
        }
        // The config the agent will read: the session's variables over the daemon's own (a kelpd started from a shell
        // passes on that shell's CLAUDE_CONFIG_DIR), as PTY builds its environment.
        let env = ProcessInfo.processInfo.environment.merging(env) { $1 }
        // A chat's own empty folder that Kelp just made for it ("No Project") has nothing in it the question guards,
        // and Overview's holds only Kelp's guide and the user's notes.
        let expectedAndSettled =
            !AgentTrust.trusts(agent: manifest.id, folders: [cwd], env: env)
            && (project.map { AgentTrust.trusts(agent: manifest.id, folders: [$0], env: env) } == true
                || ScratchChats(root: root).isFresh(cwd) || OverviewChat(root: root).holds(cwd))
        return expectedAndSettled ? manifest : out
    }
}
