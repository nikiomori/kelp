import AgentData
import Agents
import Core
import Foundation

/// A project's switches for skills, MCP servers and plugins (`addons.set`), and how a starting chat is told about them.
/// The choice is Kelp's own (UI state `addons.off.<repo>`) and reaches the agent on its command line, for that run
/// only.
extension SessionSetup {
    static func addonsOffKey(_ repo: String) -> String { "addons.off.\(repo)" }

    /// The add-ons turned off in the workspace's project, with the project's id; nothing for a folder that is in no
    /// project.
    func addonsOff(worktreeId: String?) -> (repo: String?, off: Set<String>) {
        let repo = worktreeId.flatMap { id in Log.store.attempt("the workspace \(id)") { try store.worktree(id) } ?? nil
        }?.repoId
        guard let repo else { return (nil, []) }
        let key = Self.addonsOffKey(repo)
        let saved = Log.store.attempt("UI state \(key)") { try store.uiState(prefix: key)[key] } ?? nil
        return (repo, Set((saved?.array ?? []).compactMap(\.string)))
    }

    func setAddon(_ key: String, on: Bool, worktreeId: String) throws {
        let repo = try store.worktree(named: worktreeId).repoId
        var off = addonsOff(worktreeId: worktreeId).off
        if on { off.remove(key) } else { off.insert(key) }
        try store.setUIState(Self.addonsOffKey(repo), off.isEmpty ? nil : .array(off.sorted().map(JSONValue.string)))
    }

    /// The settings file a chat of `manifest` starts with. It holds Kelp's hooks, and for Claude Code in a project
    /// also the project's switches and leave to read the pages it and its chats were given, in a file of the project's
    /// own. It is one file, because a second `--settings` would replace the first.
    func settingsFile(_ manifest: AgentManifest, worktreeId: String?) throws -> URL {
        let plain = hooksDir(manifest).appendingPathExtension("json")
        let (repo, off) = manifest.id == Session.claudeAgent ? addonsOff(worktreeId: worktreeId) : (nil, [])
        guard let repo,
            case .object(var all) = try JSONDecoder().decode(JSONValue.self, from: Data(Hooks.settingsJSON().utf8))
        else {
            try Hooks.writeSettings(to: plain)
            return plain
        }
        let pages = [GivenPages.folder(repo, in: root).path, GivenPages.toChats(repo).path]
        let extra = AddonSwitches.claudeSettings(off, plugins: AddonFiles().claudePlugins(), reads: pages)
        all.merge(extra) { _, ours in ours }
        let file = root.appendingPathComponent("hooks-\(manifest.id)-\(repo).json")
        try JSONEncoder().encode(JSONValue.object(all)).write(to: file, options: .atomic)
        return file
    }

    /// `argv`, which starts an agent on this Mac, with what Kelp gives it for this session only (nothing goes into
    /// ~/.claude): its hooks' settings, Kelp's servers and Kelp's skills. They are chosen again for a restart (not
    /// `fresh`), whose argv carries the old ones, because the project's switches and the browser skill may differ by
    /// now. The settings come after the servers, because `--mcp-config` takes every word up to the next option.
    func equipped(_ argv: [String], _ manifest: inout AgentManifest, _ rec: inout Session, fresh: Bool) throws
        -> [String]
    {
        guard rec.bot == nil else { return argv }   // OpenBot equips its bots
        var argv = argv
        if manifest.id == Session.claudeAgent { argv = withServers(argv, flag: "--mcp-config") }
        if case .settingsFlag(let flag)? = manifest.hooks {
            argv = try withSettings(argv, flag: flag, manifest: manifest, worktreeId: rec.worktreeId, fresh: fresh)
        }
        if manifest.id == Session.codexAgent { argv = withCodexSwitches(argv, worktreeId: rec.worktreeId) }
        if manifest.id == "opencode", openCode2.runs(argv) {
            let v2 = OpenCode2.argv(argv)
            argv = v2.argv
            if manifest.env[OpenCode2.serverConfig] == nil { manifest.env[OpenCode2.serverConfig] = v2.config }
        }
        if let flag = manifest.pluginDirFlag, fresh || Self.hasSkills(argv, root: root) {
            argv = Self.withoutSkills(argv, root: root, flag: flag, contextFlag: manifest.contextFlag)
            let skills = skillArgs(
                flag: flag, contextFlag: manifest.contextFlag, worktreeId: rec.worktreeId, cwd: rec.cwd,
                profile: rec.profile)
            argv += skills.argv
            rec.browser = skills.browser
        }
        // An agent with no such flag reads them from the folder it works in.
        if manifest.pluginDirFlag == nil, Session.isAgent(manifest.id) {
            rec.browser = writeProjectSkills(worktreeId: rec.worktreeId, cwd: rec.cwd)
        }
        return argv
    }

    /// `argv` with the settings file added after `flag`. A new chat gets it added; a restart, whose argv already
    /// carries the old file, gets today's file instead (the project's switches may have changed since).
    func withSettings(
        _ argv: [String], flag: String, manifest: AgentManifest, worktreeId: String?, fresh: Bool
    ) throws -> [String] {
        let file = try settingsFile(manifest, worktreeId: worktreeId).path
        if fresh { return argv + [flag, file] }
        var out = argv
        for index in out.indices.dropLast() where out[index] == flag {
            let old = URL(fileURLWithPath: out[index + 1])
            if Paths.inside(old.path, root.path), old.lastPathComponent.hasPrefix("hooks-\(manifest.id)") {
                out[index + 1] = file
            }
        }
        return out
    }

    /// The file of Kelp's own servers (`addons.add`), for every project, handed to the agents that take a servers file
    /// at start.
    var serversFile: URL { root.appendingPathComponent("mcp.json") }

    /// Kelp's servers that a chat in the workspace starts with: all of them except the ones turned off in its project.
    /// A project's `.mcp.json` isn't among them, because a branch can bring one, and the agent that reads it asks
    /// first.
    func handedServers(worktreeId: String?) -> [String: ServerEntry] {
        let off = addonsOff(worktreeId: worktreeId).off
        return ServerFiles.read(serversFile).filter { !off.contains("server:\($0.key)") }
    }

    /// A Claude Code `argv` with Kelp's servers file added, when the file holds any servers (the ones that are off are
    /// denied in its settings).
    func withServers(_ argv: [String], flag: String) -> [String] {
        let out = Self.dropping(argv) { $0 == flag && $1 == serversFile.path }
        return ServerFiles.read(serversFile).isEmpty ? out : out + [flag, serversFile.path]
    }

    /// The environment variables Kelp's servers need in a Codex chat (`ServerFiles.codex`): what they sign in with.
    func codexEnvironment(worktreeId: String?) -> [String: String] {
        ServerFiles.codex(handedServers(worktreeId: worktreeId)).environment
    }

    /// A Codex `argv` that leaves out Codex's own servers turned off here and passes Kelp's servers in, right after the
    /// program.
    /// Limit: at a restart, a `-c mcp_servers.…` the person typed themselves is taken for one of Kelp's.
    func withCodexSwitches(_ argv: [String], worktreeId: String?) -> [String] {
        var out = Self.dropping(argv) { $0 == "-c" && $1.hasPrefix("mcp_servers.") }
        let off = addonsOff(worktreeId: worktreeId).off, own = AddonFiles().codexServers()
        guard !out.isEmpty else { return out }
        // A server Codex has itself stays its own: Kelp's server of the same name isn't laid over it.
        let handed = handedServers(worktreeId: worktreeId).filter { !own.contains($0.key) }
        out.insert(contentsOf: AddonSwitches.codexArgs(off, servers: own) + ServerFiles.codex(handed).args, at: 1)
        return out
    }
}
