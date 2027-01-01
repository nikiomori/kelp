import AgentData
import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

/// A project's switches are Kelp's own, and a chat that starts hears them on its command line: Claude Code in the one
/// settings file beside Kelp's hooks, Kelp's own skill by its folder left out, a restart with today's.
@Test func whatsOffInAProjectStaysOutOfItsNewChats() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w), setup = w.d.sessions.setup
    let skills = w.root.appendingPathComponent("agent-skills")
    for name in ["kelp-settings", "kelp-terminals"] {
        try FileManager.default.createDirectory(
            at: skills.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    let claude = try setup.manifest("claude", command: nil)
    let plain = try setup.settingsFile(claude, worktreeId: wt.id)
    #expect(plain.lastPathComponent.hasPrefix("hooks-claude-"))
    #expect(try setup.settingsFile(claude, worktreeId: nil).lastPathComponent == "hooks-claude.json")
    let project = try #require(try w.d.store.worktree(wt.id)).repoId
    let folders = [GivenPages.folder(project, in: w.root), GivenPages.toChats(project)]
    let reads = JSONValue.array(folders.map { .string("Read(/\($0.path)/**)") })
    func permissions() throws -> JSONValue? {
        try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: plain))["permissions"]
    }
    #expect(try permissions() == .object(["allow": reads]))

    for key in ["skill:tabbit", "plugin:sales", "server:claude_ai_Gmail", "kelp:kelp-terminals"] {
        _ = try await w.c.call(AddonsSet(worktreeId: wt.id, key: key, on: false))
    }
    let listed = try await w.c.call(AddonsList(worktreeId: wt.id))
    #expect(listed.items.first { $0.key == "plugin:sales" }?.kind == .plugin)
    #expect(listed.items.first { $0.key == "server:claude_ai_Gmail" }?.name == "Gmail")
    #expect(listed.items.filter(\.off).count == 4)

    let file = try setup.settingsFile(claude, worktreeId: wt.id)
    #expect(file == plain)
    let written = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))
    #expect(written["hooks"] != nil)
    #expect(written["skillOverrides"] == .object(["tabbit": "off"]))
    #expect(written["enabledPlugins"] == .object(["sales@synced": false]))
    #expect(written["permissions"] == .object(["deny": .array(["mcp__claude_ai_Gmail"]), "allow": reads]))
    let args = setup.skillArgs(flag: "--plugin-dir", contextFlag: nil, worktreeId: wt.id, cwd: wt.path)
    #expect(args.argv == ["--plugin-dir", skills.path + "/kelp-settings"])

    // A restart carries the file it had: it gets today's. Someone's own --settings stays theirs.
    let old = ["claude", "--settings", w.root.path + "/hooks-claude.json", "--settings", "/mine.json"]
    #expect(
        try setup.withSettings(old, flag: "--settings", manifest: claude, worktreeId: wt.id, fresh: false)
            == ["claude", "--settings", file.path, "--settings", "/mine.json"])
    _ = try await w.c.call(AddonsSet(worktreeId: wt.id, key: "skill:tabbit", on: true))
    _ = try await w.c.call(AddonsSet(worktreeId: wt.id, key: "plugin:sales", on: true))
    _ = try await w.c.call(AddonsSet(worktreeId: wt.id, key: "server:claude_ai_Gmail", on: true))
    _ = try setup.settingsFile(claude, worktreeId: wt.id)
    #expect(try permissions() == .object(["allow": reads]))
}

@Test func switchesAsEachAgentHearsThem() {
    let off: Set = ["skill:anthropic-skills:docx", "plugin:ponytail", "server:node_repl", "kelp:kelp-vm"]
    let settings = AddonSwitches.claudeSettings(off, plugins: ["ponytail@ponytail", "sales@x"])
    #expect(settings["skillOverrides"] == .object(["anthropic-skills:docx": "off", "docx": "off"]))
    #expect(settings["enabledPlugins"] == .object(["ponytail@ponytail": false]))
    #expect(AddonSwitches.claudeSettings(["kelp:kelp-vm"], plugins: []).isEmpty)
    #expect(
        AddonSwitches.codexArgs(off, servers: ["node_repl", "other"]) == ["-c", "mcp_servers.node_repl.enabled=false"])
    let items = [
        Addon(kind: .skill, name: "tabbit", source: .yours, agents: ["claude", "codex", "cursor"], key: "skill:tabbit"),
        Addon(kind: .server, name: "node_repl", source: .yours, agents: ["codex"], key: "server:node_repl")
    ]
    let out = AddonSwitches.applied(off, to: items)
    #expect(out[0].fixed == ["codex", "cursor"] && !out[0].off)
    #expect(out[1].fixed.isEmpty && out[1].off)
    #expect(out.dropFirst(2).map(\.id) == ["skill:kelp-vm", "plugin:ponytail", "skill:anthropic-skills:docx"])
}

/// A server added through Kelp sits in Kelp's own file and goes to the agents that take one at a start: Claude Code by
/// the file, Codex on its command line, with what it signs in with in the chat's environment and not in the command.
@Test func aServerAddedOnceGoesToTheAgentsThatTakeOne() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w), setup = w.d.sessions.setup
    let entry = ServerEntry(command: "npx", args: ["-y", "pkg"], env: ["API_KEY": "secret"])
    _ = try await w.c.call(AddonsAdd(worktreeId: wt.id, name: "context7", entry: entry))
    _ = try await w.c.call(
        AddonsAdd(
            worktreeId: wt.id, name: "linear", entry: ServerEntry(url: "https://l.app/mcp", headers: ["Auth": "t"])))
    #expect(ServerFiles.read(setup.serversFile)["context7"] == entry)
    let mode = try FileManager.default.attributesOfItem(atPath: setup.serversFile.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    let listed = try await w.c.call(AddonsList(worktreeId: wt.id)).items.first { $0.key == "server:context7" }
    #expect(listed?.origin == Addon.kept && listed?.agents == ["claude", "codex"] && listed?.fixed == [])

    #expect(setup.withServers(["claude"], flag: "--mcp-config") == ["claude", "--mcp-config", setup.serversFile.path])
    let codex = setup.withCodexSwitches(["codex", "resume", "--last"], worktreeId: wt.id)
    #expect(
        codex == [
            "codex", "-c", #"mcp_servers.context7={command="npx",args=["-y","pkg"],env_vars=["API_KEY"]}"#,
            "-c", #"mcp_servers.linear={url="https://l.app/mcp",env_http_headers={"Auth"="KELP_MCP_LINEAR_AUTH"}}"#,
            "resume", "--last"
        ])
    #expect(!codex.joined().contains("secret"))
    #expect(setup.codexEnvironment(worktreeId: wt.id) == ["API_KEY": "secret", "KELP_MCP_LINEAR_AUTH": "t"])
    #expect(setup.withCodexSwitches(codex, worktreeId: wt.id) == codex)   // a restart's, chosen again

    // Off in the project: Codex isn't handed it; Claude Code's settings deny it (the file is one for every project).
    _ = try await w.c.call(AddonsSet(worktreeId: wt.id, key: "server:context7", on: false))
    #expect(setup.withCodexSwitches(["codex"], worktreeId: wt.id).count == 3)
    _ = try await w.c.call(AddonsRemove(worktreeId: wt.id, key: "server:context7"))
    _ = try await w.c.call(AddonsRemove(worktreeId: wt.id, key: "server:linear"))
    #expect(setup.withServers(["claude", "--mcp-config", setup.serversFile.path], flag: "--mcp-config") == ["claude"])
    #expect(setup.addonsOff(worktreeId: wt.id).off.isEmpty)
    await #expect(throws: (any Error).self) {
        _ = try await w.c.call(AddonsRemove(worktreeId: wt.id, key: "server:pencil"))
    }
}

/// Dropping a flag drops its value with it, every time it appears; a flag without a value, or with another value, stays.
@Test(arguments: [
    (["claude", "-c", "x", "--go", "-c", "x"], ["claude", "--go"]),
    (["claude", "-c", "y", "-c"], ["claude", "-c", "y", "-c"]),
    (["-c", "-c", "x"], ["-c"]),
    ([String](), [String]())
])
func droppingAFlagTakesItsValue(argv: [String], left: [String]) {
    #expect(SessionSetup.dropping(argv) { $0 == "-c" && $1 == "x" } == left)
}

/// A server's entry is read back for editing; only a skill of the person's own is moved or linked.
@Test func entriesAreReadBackAndOnlyOwnSkillsMove() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let entry = ServerEntry(command: "npx", args: ["-y", "pkg"])
    _ = try await w.c.call(AddonsAdd(worktreeId: wt.id, name: "context7", entry: entry, project: true))
    #expect(try await w.c.call(AddonsEntry(worktreeId: wt.id, key: "server:context7")) == entry)
    await #expect(throws: (any Error).self) {
        _ = try await w.c.call(AddonsEntry(worktreeId: wt.id, key: "server:none"))
    }
    // A plugin's skill (plugin:skill) and a server aren't the person's own; a skill of theirs that isn't there fails too.
    let notOwn = "only a skill in your own folders"
    for (key, says) in [("skill:sales:call-prep", notOwn), ("server:context7", notOwn), ("skill:no-such-skill", nil)] {
        let trash = await #expect(throws: RPCError.self) {
            _ = try await w.c.call(AddonsTrash(worktreeId: wt.id, key: key))
        }
        let link = await #expect(throws: RPCError.self) {
            _ = try await w.c.call(AddonsLink(worktreeId: wt.id, key: key))
        }
        if let says { #expect([trash, link].allSatisfy { $0?.message.contains(says) == true }, "\(key)") }
    }
    await #expect(throws: (any Error).self) {
        _ = try await w.c.call(AddonsInstall(worktreeId: wt.id, source: "not a place"))
    }
}

/// An agent with no flag for Kelp's skills (Codex, Antigravity, Grok) finds them in the folder it works in, out of git;
/// one turned off in the project goes from there too, and a skill of the project's own named like Kelp's stays.
@Test func kelpsSkillsGoIntoTheProjectForAgentsWithoutAFlag() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w), setup = w.d.sessions.setup
    let skills = w.root.appendingPathComponent("agent-skills")
    for name in ["kelp-settings", "kelp-terminals"] {
        let file = skills.appendingPathComponent("\(name)/skills/\(name)/SKILL.md")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "---\nname: \(name)\n---\n".write(to: file, atomically: true, encoding: .utf8)
    }
    _ = setup.writeProjectSkills(worktreeId: wt.id, cwd: wt.path)
    let folder = URL(fileURLWithPath: wt.path).appendingPathComponent(".agents/skills")
    let listed = { (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.sorted() ?? [] }
    #expect(listed() == ["kelp-settings", "kelp-terminals"])
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("kelp-settings/SKILL.md").path))
    let exclude = try String(
        contentsOf: URL(fileURLWithPath: wt.path).appendingPathComponent(".git/info/exclude"), encoding: .utf8)
    #expect(exclude.contains("/.agents/skills/kelp-*/"))
    let theirs = folder.appendingPathComponent("kelp-deploy/SKILL.md")
    try FileManager.default.createDirectory(at: theirs.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "---\nname: kelp-deploy\n---\n".write(to: theirs, atomically: true, encoding: .utf8)
    _ = try await w.c.call(AddonsSet(worktreeId: wt.id, key: "kelp:kelp-terminals", on: false))
    _ = setup.writeProjectSkills(worktreeId: wt.id, cwd: wt.path)
    #expect(listed() == ["kelp-deploy", "kelp-settings"])
}

/// Pi reads the project's `.agents/skills` besides the folders it's handed, and warns about a skill it finds in both:
/// where another agent left a copy, Pi is handed that copy, made today's. Claude Code's flag takes the plugin's folder.
@Test func piIsHandedTheProjectsCopyOfASkill() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w), setup = w.d.sessions.setup, fm = FileManager.default
    let skills = w.root.appendingPathComponent("agent-skills")
    let folder = URL(fileURLWithPath: wt.path).appendingPathComponent(".agents/skills")
    let copied = folder.appendingPathComponent("kelp-settings/SKILL.md")
    for (file, text) in [
        (skills.appendingPathComponent("kelp-settings/skills/kelp-settings/SKILL.md"), "today's"),
        (skills.appendingPathComponent("kelp-terminals/skills/kelp-terminals/SKILL.md"), "today's"),
        (copied, "last week's")
    ] {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    let mine = ["--skill", "/mine/kelp-settings"]
    let launched = { (agent: String, flag: String) in
        var env: [String: String] = [:]
        let argv =
            ["/bin/sh"] + ["kelp-settings", "kelp-terminals"].flatMap { [flag, skills.path + "/" + $0] } + mine
        let run = try setup.launchArgv(argv, cwd: wt.path, manifest: setup.manifest(agent, command: nil), env: &env)
        return (argv: argv, run: run)
    }

    let claude = try launched("claude", "--plugin-dir")
    #expect(claude.run == claude.argv)
    #expect(try String(contentsOf: copied, encoding: .utf8) == "last week's")

    // It also gets the extension that brings its words, at each start and not in its record.
    let pi = try launched("pi", "--skill"), words = w.root.appendingPathComponent("hooks-pi.js")
    #expect(
        pi.run == [
            "/bin/sh", "-e", words.path, "--skill", folder.path + "/kelp-settings", "--skill",
            skills.path + "/kelp-terminals"
        ] + mine)
    #expect(try String(contentsOf: words, encoding: .utf8) == Hooks.extensionJS)
    #expect(try String(contentsOf: copied, encoding: .utf8) == "today's")
    #expect(try fm.contentsOfDirectory(atPath: folder.path) == ["kelp-settings"])
}

/// Tidy Up keeps the files as they were (a memory index: its whole folder), puts the brief beside them, and hands the
/// agent one line that points at it; addons.list then knows the copy, for Compare with Before Tidy Up.
@Test func tidyUpKeepsTheFilesAndPointsTheAgentAtItsBrief() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let agents = URL(fileURLWithPath: wt.path).appendingPathComponent("AGENTS.md")
    try "# Rules\n- run `swift test`\n".write(to: agents, atomically: true, encoding: .utf8)
    let memory = w.root.appendingPathComponent("claude-memory")
    try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
    try "- [A](a.md) — hook\n".write(to: memory.appendingPathComponent("MEMORY.md"), atomically: true, encoding: .utf8)
    try "a".write(to: memory.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
    let index = memory.appendingPathComponent("MEMORY.md").path
    let prompt = try await w.c.call(AddonsTidy(worktreeId: wt.id, paths: [agents.path, index]))
    let brief = try #require(prompt.firstMatch(of: /Read (\S+brief\.md)/).map { String($0.1) })
    let text = try String(contentsOfFile: brief, encoding: .utf8)
    #expect(text.contains((brief as NSString).deletingLastPathComponent + "/before before you start"))
    #expect(prompt.contains("Claude Code's memory in \(memory.path)/"))
    #expect(TidyRuns.before(agents.path, root: w.root)?.hasSuffix("/before" + agents.path) == true)
    let kept = try #require(TidyRuns.before(index, root: w.root))
    #expect(FileManager.default.fileExists(atPath: kept + "/a.md"))
    await #expect(throws: (any Error).self) {
        _ = try await w.c.call(AddonsTidy(worktreeId: wt.id, paths: [w.root.appendingPathComponent("none.md").path]))
    }
}

/// After an agent has tidied up, addons.list says what every chat reads now against before, the diff tab shows the
/// change by file name, and Undo puts the copies back (keeping what the agent wrote) and ends the review.
@Test func aTidyUpIsReviewedAndUndone() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let agents = URL(fileURLWithPath: wt.path).appendingPathComponent("AGENTS.md")
    let long = (1...80).map { "- rule \($0), said at length so it costs tokens" }.joined(separator: "\n") + "\n"
    try long.write(to: agents, atomically: true, encoding: .utf8)
    _ = try await w.c.call(AddonsTidy(worktreeId: wt.id, paths: [agents.path]))
    try "- rule 1\n".write(to: agents, atomically: true, encoding: .utf8)
    let tidied = try #require(try await w.c.call(AddonsList(worktreeId: wt.id)).tidied)
    #expect(tidied.changed == 1 && tidied.tokensNow < tidied.tokensBefore)
    let diff = try await w.c.call(GitDiff(id: wt.id, source: .tidy))
    #expect(diff.map(\.path) == ["AGENTS.md"])
    _ = try await w.c.call(AddonsTidyEnd(worktreeId: wt.id, undo: true))
    #expect(try String(contentsOf: agents, encoding: .utf8) == long)
    #expect(try await w.c.call(AddonsList(worktreeId: wt.id)).tidied == nil)
    await #expect(throws: (any Error).self) { _ = try await w.c.call(AddonsTidyEnd(worktreeId: wt.id, undo: false)) }
}

/// An Undo that stopped midway (a file it couldn't put back) can be tried again: what it put back stays, and what the
/// agent wrote is still kept in `after/`.
@Test func aTidyUndoThatStoppedMidwayCanBeTriedAgain() throws {
    let dir = tmp(), run = dir.appendingPathComponent("run"), kept = dir.appendingPathComponent("AGENTS.md").path
    let copy = run.path + "/before" + kept
    try FileManager.default.createDirectory(
        atPath: (copy as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try "long\n".write(toFile: copy, atomically: true, encoding: .utf8)
    try "short\n".write(toFile: kept, atomically: true, encoding: .utf8)
    let info = TidyRuns.Info(worktreeId: "w", kept: [kept])
    try TidyRuns.undo(run, info)
    try TidyRuns.undo(run, info)   // tried again
    #expect(try String(contentsOfFile: kept, encoding: .utf8) == "long\n")
    #expect(try String(contentsOfFile: run.path + "/after" + kept, encoding: .utf8) == "short\n")
}

/// Servers added at once are all kept, and a file that is a link stays one: what it points at is written.
@Test func serversAddedAtOnceAreAllKeptThroughALink() throws {
    let dir = tmp(), file = dir.appendingPathComponent("shared.json"), link = dir.appendingPathComponent(".mcp.json")
    try Data(#"{"other": 1, "mcpServers": {}}"#.utf8).write(to: file)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    let failed = OSAllocatedUnfairLock(initialState: 0)
    DispatchQueue.concurrentPerform(iterations: 40) { index in
        do { try ServerFiles.write("s\(index)", ServerEntry(command: "run"), to: link) } catch {
            failed.withLock { $0 += 1 }
        }
    }
    #expect(failed.withLock { $0 } == 0)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == file.path)
    #expect(ServerFiles.read(file).count == 40)
    #expect(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))["other"] == 1)
}
