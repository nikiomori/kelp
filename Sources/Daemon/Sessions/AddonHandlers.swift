import AgentData
import Core
import Foundation

// addons.*: what the workspace's agents get, read from their own files and from a chat's own record.

/// What `addons.*` handlers are given: the agents' setup (a chat's account profile, where Kelp's own skills are) and
/// the sessions running, not the whole of `Sessions`.
struct AgentAddons {
    let setup: SessionSetup, live: SessionTable
    var store: Store { setup.store }
    var remotes: Remotes { setup.remotes }
    var root: URL { setup.root }
    var agentUsage: AgentUsage { setup.agentUsage }
    func existing(_ id: String) -> LiveSession? { live[id] }
    /// Whether the agents of the project at `path` and their files are on this Mac. A remote project's are on its host.
    func areHere(_ path: String) -> Bool { remotes.of(path) == nil }
}

extension AddonsList: Handled {
    static let agents = AgentAccess.reads
    func handle(_ addons: AgentAddons) throws -> Addons {
        let worktree = try addons.store.worktree(named: worktreeId)
        guard addons.areHere(worktree.path) else { return Addons(items: [], chat: false) }
        let chat = try session.flatMap { id in try addons.existing(id)?.snapshot ?? addons.store.session(id) }
        let loaded = chat.flatMap(addons.agentUsage.conversations.transcript(of:))
            .flatMap(ClaudeLoaded.read(transcript:))
        let kelp = WebApp.folders(in: Paths.agentSkills(in: addons.root)).map(\.lastPathComponent)
        // An account profile's chat reads that profile's folder.
        let own = chat?.profile.flatMap { addons.setup.profile($0, agent: Session.claudeAgent) }.map {
            URL(fileURLWithPath: $0.dir)
        }
        let files = own.map { AddonFiles(claude: $0) } ?? AddonFiles()
        let kept = ServerFiles.read(addons.setup.serversFile).keys.sorted()
        // Which skills are Claude Code's own is learnt from its /context, which is read once here if nothing has read
        // it yet.
        if loaded != nil, ClaudeBuiltIns.names == nil, let chat { _ = addons.setup.claudeSetup(chat) }
        let (items, gone) = AddonList.list(
            loaded: loaded, files: files, cwd: chat?.cwd ?? worktree.path, kelp: kelp.sorted(), kept: kept,
            builtIn: ClaudeBuiltIns.names, kelpHome: addons.root)
        let off = addons.setup.addonsOff(worktreeId: worktreeId).off
        var all = AddonSwitches.applied(off, to: items)
        // A plugin that's off has no listed skill to say which install it is, so its line still names the install, for
        // uninstalling.
        if all.contains(where: { $0.kind == .plugin }) {
            let plugins = files.plugins()
            for index in all.indices where all[index].kind == .plugin {
                all[index].plugin = plugins[all[index].name]?.id
            }
        }
        // Compares what each instruction file says with what's on disk. It is read every time, because the files change
        // under the chats.
        for index in all.indices where all[index].kind == .instructions {
            guard let path = all[index].path else { continue }
            all[index].check = InstructionChecks.check(path, cwd: chat?.cwd ?? worktree.path)
            all[index].check?.before = TidyRuns.before(path, root: addons.root)
        }
        return Addons(items: all, chat: loaded != nil, gone: gone, tidied: tidied(addons))
    }

    /// The workspace's Tidy Up waiting for review, with what it saved.
    private func tidied(_ addons: AgentAddons) -> Tidied? {
        guard let (run, info) = TidyRuns.open(worktreeId, root: addons.root) else { return nil }
        let changed: Int
        do { changed = try TidyRuns.diff(run, info, remotes: addons.remotes).count } catch { return nil }
        return Tidied(
            tokensBefore: TidyRuns.tokens(info, base: run.path + "/before"), tokensNow: TidyRuns.tokens(info, base: ""),
            changed: changed)
    }
}

extension SessionOwnCommands: Handled {
    func handle(_ addons: AgentAddons) throws -> [SessionOffers.Command] {
        // A paused chat is asked for as it's opened, before it runs.
        guard let chat = try addons.existing(id)?.snapshot ?? addons.store.session(id), addons.areHere(chat.cwd),
            let manifest = addons.setup.agent(chat.agent)
        else { return [] }
        let env = addons.setup.askingEnv(manifest, profile: chat.kelpProfile, account: chat.profile)
        return OwnCommands.of(manifest.id, cwd: chat.cwd, env: env)
    }
}

extension AddonsSet: Handled {
    func handle(_ addons: AgentAddons) throws -> Done {
        try addons.setup.setAddon(key, on: on, worktreeId: worktreeId)
        return Done()
    }
}

extension AddonsAdd: Handled {
    func handle(_ addons: AgentAddons) throws -> Done {
        let setup = addons.setup, worktree = try setup.store.worktree(named: worktreeId)
        let found = entry ?? from.flatMap { AddonFiles().entry(name, of: $0, cwd: worktree.path) }
        guard let found, found.command != nil || found.url != nil else {
            throw RPCError.invalidParams("a server needs a command or an address")
        }
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            throw RPCError.invalidParams("a server's name is letters, digits, - and _")
        }
        let file = project ? URL(fileURLWithPath: worktree.path).appendingPathComponent(".mcp.json") : setup.serversFile
        try ServerFiles.write(name, found, to: file)
        // Kelp's own servers file holds what servers sign in with, so only the person may read it.
        if !project { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        return Done()
    }
}

extension AddonsRemove: Handled {
    func handle(_ addons: AgentAddons) throws -> Done {
        let setup = addons.setup, worktree = try setup.store.worktree(named: worktreeId)
        guard key.hasPrefix("server:") else { throw RPCError.invalidParams("only a server is removed") }
        let name = String(key.dropFirst(7)), mine = setup.serversFile
        let shared = URL(fileURLWithPath: worktree.path).appendingPathComponent(".mcp.json")
        guard let file = [mine, shared].first(where: { ServerFiles.read($0)[name] != nil }) else {
            throw RPCError.invalidParams("Kelp didn't add \(name): it's in the agent's own settings")
        }
        try ServerFiles.write(name, nil, to: file)
        try setup.setAddon(key, on: true, worktreeId: worktreeId)   // its switch goes with it
        return Done()
    }
}

extension AddonsEntry: Handled {
    func handle(_ addons: AgentAddons) throws -> ServerEntry {
        let setup = addons.setup, worktree = try setup.store.worktree(named: worktreeId)
        let name = String(key.dropFirst("server:".count))
        let shared = URL(fileURLWithPath: worktree.path).appendingPathComponent(".mcp.json")
        let files = AddonFiles()
        let found =
            ServerFiles.read(setup.serversFile)[name] ?? ServerFiles.read(shared)[name]
            ?? files.entry(name, of: Session.claudeAgent, cwd: worktree.path)
            ?? files.entry(name, of: Session.codexAgent, cwd: worktree.path)
        guard key.hasPrefix("server:"), let found else {
            throw RPCError.invalidParams("no file here names a server \(name)")
        }
        return found
    }
}

/// Returns the skill `key` names when it is a skill of the person's own. Anything else isn't theirs to move, so it
/// throws.
private func ownSkill(_ key: String) throws -> String {
    guard key.hasPrefix("skill:"), !key.dropFirst(6).contains(":") else {
        throw RPCError.invalidParams("only a skill in your own folders or the project's")
    }
    return String(key.dropFirst(6))
}

extension AddonsTrash: Handled {
    func handle(_ addons: AgentAddons) throws -> Done {
        let setup = addons.setup, worktree = try setup.store.worktree(named: worktreeId)
        try AddonFiles().trashSkill(try ownSkill(key), cwd: worktree.path)
        try setup.setAddon(key, on: true, worktreeId: worktreeId)   // its switch goes with it
        return Done()
    }
}

extension AddonsLink: Handled {
    func handle(_ addons: AgentAddons) throws -> Done {
        let worktree = try addons.setup.store.worktree(named: worktreeId)
        try AddonFiles().linkSkill(try ownSkill(key), cwd: worktree.path)
        return Done()
    }
}

extension AddonsInstall: Handled {
    func handle(_ addons: AgentAddons) throws -> [String] {
        let worktree = try addons.setup.store.worktree(named: worktreeId), files = AddonFiles()
        guard let source, !source.isEmpty else {
            return [try files.newSkill(name ?? "", cwd: worktree.path, project: project)]
        }
        let local = URL(fileURLWithPath: (source as NSString).expandingTildeInPath)
        if FileManager.default.fileExists(atPath: local.path) {
            return try files.installSkills(from: local, cwd: worktree.path, project: project)
        }
        // From a repository: one shallow clone into a folder named after it, read, then removed.
        guard let url = URL(string: source), ["https", "ssh", "git"].contains(url.scheme ?? "") else {
            throw RPCError.invalidParams("a folder here or a git address: \(source)")
        }
        let name = url.deletingPathExtension().lastPathComponent
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-skill-\(UUID().uuidString)")
        defer { FileManager.default.removeIfAny(temp) }
        let clone = temp.appendingPathComponent(name)
        try Paths.ensure(temp)
        let result = try Subprocess.run(
            [try LoginPath.resolve("git"), "clone", "--depth", "1", "--quiet", source, clone.path], cwd: temp.path,
            env: ["GIT_TERMINAL_PROMPT": "0", "PATH": Sessions.childPath], timeLimit: 90)
        guard result.status == 0, !result.timedOut else {
            let said = String(decoding: result.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw RPCError.internalError("git couldn't fetch it: \(said.isEmpty ? "no answer" : said)")
        }
        return try files.installSkills(from: clone, cwd: worktree.path, project: project)
    }
}

extension Methods {
    static let addonMethods: [any Answered.Type] = [
        AddonsList.self, AddonsSet.self, AddonsAdd.self, AddonsRemove.self, AddonsEntry.self, AddonsTrash.self,
        AddonsLink.self, AddonsInstall.self, AddonsTidy.self, AddonsTidyEnd.self
    ]
}
