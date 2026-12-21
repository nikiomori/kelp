import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon

/// A remote project on a stand-in host (`localSSH`: the host is this Mac, touched before the daemon starts), its
/// workspace, and its folder there.
func remoteProject(_ c: RPCClient, host: String = "box") async throws -> (
    repo: Repo, workspace: Worktree, there: String
) {
    _ = localSSH
    let there = try makeRepo()
    let repo: Repo = try await c.call(
        "repo.addRemote", .obj(["host": .string(host), "path": .string(there)]), as: Repo.self)
    let workspace = try #require(try await c.call("worktree.list", as: [Worktree].self).first { $0.repoId == repo.id })
    return (repo, workspace, there)
}

/// A remote project's commands are its .kelp.yaml on the host, asked for when someone looks at them, and trusted as
/// shown, as here.
@Test func aRemoteProjectsCommandsAreItsHostsKelpYaml() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (_, workspace, there) = try await remoteProject(c)
    try "script.hello: echo hi\n".write(toFile: there + "/.kelp.yaml", atomically: true, encoding: .utf8)
    let shown = try await c.call(ScriptsList(worktreeId: workspace.id))
    #expect(shown.scripts == [.init(name: "hello", command: "echo hi")])
    _ = try await trustAsShown(c, .string(workspace.id))
}

/// A remote Claude Code's chat comes back with its conversation once the host has it; with nothing typed yet it starts
/// under its id again rather than stop at "No conversation found".
@Test func aRemoteChatResumesOnlyAConversationThere() async throws {
    _ = localSSH
    var claude = AgentManifest(id: "claude", name: "Claude Code", command: "/bin/bash", args: ["-c", "sleep 30", "x"])
    claude.sessionIdFlag = "--session-id"
    claude.resumeIdFlag = "--resume"
    let (d, c, _) = try daemon(agents: [claude])
    defer { d.stop() }
    let host = tmp()
    d.agentUsage.conversations.hostClaude.withLock { $0 = ShellQuote.word(host.path) }
    let (_, workspace, there) = try await remoteProject(c)
    let session = try await c.call(SessionCreate(worktreeId: workspace.id, agent: "claude"))
    let manifest = try d.sessions.setup.manifest("claude", command: nil, fallbackArgv: session.argv)
    #expect(!d.sessions.setup.resumeArgv(session, manifest).contains("--resume"))
    let folder = host.appendingPathComponent(
        "projects/" + (try #require(Paths.real(there))).replacing(/[^A-Za-z0-9]/, with: "-"))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try "{}\n".write(
        to: folder.appendingPathComponent(session.id.lowercased() + ".jsonl"), atomically: true, encoding: .utf8)
    #expect(d.sessions.setup.resumeArgv(session, manifest).contains("--resume"))
    _ = try await c.call(SessionKill(id: session.id))
}

/// A remote project's workspace follows the branch checked out on its host, as its git is read (no file events there).
@Test func aRemoteWorkspaceFollowsItsHostsBranch() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (_, workspace, there) = try await remoteProject(c)
    try Git.run(["switch", "-q", "-c", "feature"], cwd: there, remotes: .none)
    _ = await d.topic(Watches.Key(topic: .git, key: workspace.id)).read(false)
    #expect(try d.store.worktree(workspace.id)?.branch == "feature")
}

/// A routine of a remote project doesn't leave its agent waiting for a password nobody sees: the host is connected
/// first without one, and when that fails the run says why at once.
@Test func aRemoteRoutineSaysWhyItsHostWasntReached() async throws {
    _ = localSSH
    let (d, c, _) = try daemon(agents: [AgentManifest(id: "bot", name: "Bot", command: "/bin/cat")])
    defer { d.stop() }
    let host = "flaky-\(UUID().uuidString.prefix(6))"
    let (repo, _, _) = try await remoteProject(c, host: host)
    let shim = URL(fileURLWithPath: localSSH).deletingLastPathComponent()
    for mark in ["down-", "unreachable-"] {
        FileManager.default.createFile(atPath: shim.appendingPathComponent(mark + host).path, contents: nil)
    }
    defer {
        for mark in ["down-", "unreachable-"] {
            try? FileManager.default.removeItem(at: shim.appendingPathComponent(mark + host))
        }
    }
    let routine = try await c.call(
        RoutineSet(routine: Routine(name: "Nightly", repoId: repo.id, agent: "bot", prompt: "x")))
    await #expect {
        try await c.call(RoutineRun(id: routine.id))
    } throws: { error in
        (error as? RPCError)?.message == "Can't reach \(host): ssh: Could not resolve hostname \(host)"
    }
}

/// With terminals kept in tmux, a remote project's terminal is kept in a tmux session of its own on the host, as its
/// agents are: a dropped connection leaves it there to come back to.
@Test func aRemoteTerminalIsKeptInTmuxOnItsHost() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (_, workspace, _) = try await remoteProject(c)
    _ = try await c.call(SettingsSet(key: SettingKeys.tmux.key, value: true))
    let terminal = try await c.call(SessionCreate(worktreeId: workspace.id))
    #expect(terminal.tmux.map(Tmux.isOwn) == true && Tmux.session(terminal.argv) == nil)
    _ = try await c.call(SessionKill(id: terminal.id))
}

/// A remote project's files are made, renamed, copied and thrown away on its host as here: a taken name is never written
/// over, a copy gets a free name, and what's trashed comes back by moving it again (Undo).
@Test func aRemoteProjectsFilesAreChangedOnItsHost() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (repo, _, there) = try await remoteProject(c)
    let here = repo.path, fm = FileManager.default
    let made = try await c.call(FilesCreate(path: here + "/docs/a b.md", text: "hi\n"))
    #expect(made == here + "/docs/a b.md")
    #expect(try String(contentsOfFile: there + "/docs/a b.md", encoding: .utf8) == "hi\n")
    await expectRefusal(says: "is taken") { try await c.call(FilesCreate(path: made, text: "over")) }
    #expect(try String(contentsOfFile: there + "/docs/a b.md", encoding: .utf8) == "hi\n", "not written over")
    #expect(try await c.call(FilesCreate(path: made, text: "x", unique: true)) == here + "/docs/a b 2.md")
    #expect(try await c.call(FilesCreate(path: here + "/src", folder: true)) == here + "/src")

    let moved = try await c.call(FilesMove(pairs: [FileMove(from: made, to: here + "/src/a b.md")]))
    #expect(
        moved.error == nil && fm.fileExists(atPath: there + "/src/a b.md")
            && !fm.fileExists(atPath: there + "/docs/a b.md"))
    let copied = try await c.call(FilesCopy(paths: [here + "/src/a b.md"], into: here + "/src"))
    #expect(copied.made == [here + "/src/a b copy.md"])

    let trashed = try await c.call(FilesTrash(paths: [here + "/src/a b copy.md"]))
    let gone = try #require(trashed.done.first)
    #expect(!fm.fileExists(atPath: there + "/src/a b copy.md") && gone.to.hasPrefix(here + "/.git/kelp-trash/"))
    #expect(try Git.run(["status", "--porcelain"], cwd: there, remotes: .none).contains("kelp-trash") == false)
    _ = try await c.call(FilesMove(pairs: [FileMove(from: gone.to, to: gone.from)]))   // Undo
    #expect(fm.fileExists(atPath: there + "/src/a b copy.md"))
}

/// A remote chat is forked and handed off on its host, as here: the fork goes on from its conversation there, and the
/// brief the next agent reads is copied to the host.
@Test func aRemoteChatIsForkedAndHandedOffOnItsHost() async throws {
    _ = localSSH
    var claude = AgentManifest(id: "claude", name: "Claude Code", command: "/bin/bash", args: ["-c", "sleep 30", "x"])
    claude.sessionIdFlag = "--session-id"
    claude.resumeIdFlag = "--resume"
    claude.transcript = .claude
    let (d, c, _) = try daemon(agents: [claude])
    defer { d.stop() }
    let host = tmp()
    d.agentUsage.conversations.hostClaude.withLock { $0 = ShellQuote.word(host.path) }
    let (_, workspace, there) = try await remoteProject(c)
    let session = try await c.call(SessionCreate(worktreeId: workspace.id, agent: "claude"))
    let folder = host.appendingPathComponent(
        "projects/" + (try #require(Paths.real(there))).replacing(/[^A-Za-z0-9]/, with: "-"))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try #"""
    {"type":"user","message":{"role":"user","content":"Make the loop faster"}}
    {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done: it caches now."}]}}
    """#.write(to: folder.appendingPathComponent(session.id.lowercased() + ".jsonl"), atomically: true, encoding: .utf8)

    let fork = try await c.call(SessionFork(id: session.id))
    #expect(fork.argv.contains("--fork-session") && fork.argv.contains(session.id.lowercased()))
    let next = try await c.call(SessionHandoff(id: session.id, agent: "claude", full: false, prompt: "Go on."))
    let brief = try String(
        contentsOfFile: try #require(Paths.real(there)) + "/.git/kelp-handoff/\(session.id).md", encoding: .utf8)
    #expect(brief.contains("Make the loop faster") && brief.contains("it caches now"))
    for id in [session.id, fork.id, next.id] { _ = try await c.call(SessionKill(id: id)) }
}

/// A remote agent gets its Environment settings on the host, as here.
@Test func aRemoteAgentGetsItsEnvironment() async throws {
    _ = localSSH
    let out = tmp().appendingPathComponent("env")
    let agent = AgentManifest(
        id: "bot", name: "Bot", command: "/bin/sh",
        args: ["-c", #"echo "$GREETING $COLORTERM" > \#(out.path); sleep 30"#],
        env: ["GREETING": "hello there"])
    let (d, c, _) = try daemon(agents: [agent])
    defer { d.stop() }
    let (_, workspace, _) = try await remoteProject(c)
    let session = try await c.call(SessionCreate(worktreeId: workspace.id, agent: "bot"))
    #expect(try await waitFor(10) { (try? String(contentsOf: out, encoding: .utf8)) == "hello there truecolor\n" })
    _ = try await c.call(SessionKill(id: session.id))
}

/// An open file of a remote project follows its host: an agent's edit there comes as a new version (its digest, as
/// files.read says it), and a file gone as none.
@Test func aRemoteFilesVersionFollowsItsHost() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (repo, _, there) = try await remoteProject(c)
    let path = repo.path + "/a.txt", read = d.topic(Watches.Key(topic: .file, key: path)).read
    func stamp() async throws -> FileStamp?? {   // nil: nothing read; .some(nil): gone
        guard let line = await read(false).0 else { return nil }
        return .some(try JSONDecoder().decode(JSONValue.self, from: line)["params"]?["stamp"]?.string)
    }
    #expect(try await stamp() == .some(try await c.call(FilesRead(path: path)).stamp))
    try "an agent's\n".write(toFile: there + "/a.txt", atomically: true, encoding: .utf8)
    #expect(try await stamp() == .some(FileService.digest(Data("an agent's\n".utf8))))
    try FileManager.default.removeItem(atPath: there + "/a.txt")
    #expect(try await stamp() == .some(nil))
}

/// A remote chat's context meter reads the end of its conversation on the host, over the connection its tab has open.
@Test func aRemoteChatsContextIsReadOnItsHost() async throws {
    _ = localSSH
    var claude = AgentManifest(id: "claude", name: "Claude Code", command: "/bin/bash", args: ["-c", "sleep 30", "x"])
    claude.sessionIdFlag = "--session-id"
    claude.resumeIdFlag = "--resume"
    let (d, c, _) = try daemon(agents: [claude])
    defer { d.stop() }
    let host = tmp()
    d.agentUsage.conversations.hostClaude.withLock { $0 = ShellQuote.word(host.path) }
    let (_, workspace, there) = try await remoteProject(c)
    let session = try await c.call(SessionCreate(worktreeId: workspace.id, agent: "claude"))
    let folder = host.appendingPathComponent(
        "projects/" + (try #require(Paths.real(there))).replacing(/[^A-Za-z0-9]/, with: "-"))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try
        #"{"type":"assistant","message":{"model":"m","usage":{"input_tokens":2,"cache_read_input_tokens":250000,"cache_creation_input_tokens":8,"output_tokens":90}}}"#
        .write(to: folder.appendingPathComponent(session.id.lowercased() + ".jsonl"), atomically: true, encoding: .utf8)
    let usage = try await c.call(SessionContextWindow(id: session.id))
    #expect(usage?.used == 250_010)
    _ = try await c.call(SessionKill(id: session.id))
}

/// A host's key as the trust question shows it: its fingerprint and kind, as ssh-keygen says them.
@Test func aHostsKeyIsShownAsSshShowsIt() throws {
    let dir = tmp(), key = dir.appendingPathComponent("k")
    _ = try Subprocess.output(["/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", key.path], cwd: "/")
    let pub = try String(contentsOf: dir.appendingPathComponent("k.pub"), encoding: .utf8)
        .split(separator: " ").prefix(2).joined(separator: " ")
    let shown = String(
        decoding: try Subprocess.output(["/usr/bin/ssh-keygen", "-l", "-f", key.path + ".pub"], cwd: "/"), as: UTF8.self
    )
    let found = try #require(keyFingerprint(["[box]:2222 " + pub]))
    #expect(shown.contains(found.fingerprint) && found.kind == "ED25519")
}

/// What isn't a host, as ssh would read an option, has no key to show or trust.
@Test func aHostKeyIsAskedOnlyOfAHost() async throws {
    let (d, c, _) = try daemon()
    defer { d.stop() }
    #expect(try await c.call(RemoteHostKey(host: "-oProxyCommand=x")) == nil)
    await expectRefusal(says: "not trusted") {
        try await c.call(RemoteTrustHost(host: "-oProxyCommand=x", fingerprint: "SHA256:x"))
    }
}

/// An account profile is a folder on this Mac: a chat on a host is refused one, saying so, rather than signed in to the
/// host's own account under the profile's name.
@Test func aRemoteChatTakesNoAccountProfile() async throws {
    _ = localSSH
    let (d, c, _) = try daemon(agents: [AgentManifest(id: "bot", name: "Bot", command: "/bin/cat")])
    defer { d.stop() }
    let (_, workspace, _) = try await remoteProject(c)
    await #expect {
        try await c.call(SessionCreate(worktreeId: workspace.id, agent: "bot", profile: "work"))
    } throws: { ($0 as? RPCError)?.message.contains("Account profiles are for agents on this Mac") == true }
}

/// An extension's command in a remote project runs here from the home folder, never in the project's folder here (its
/// git would walk up into another repository), and is told where the project is.
@Test func anExtensionsCommandIsToldWhereARemoteProjectIs() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (repo, _, there) = try await remoteProject(c)
    let ran = try await c.call(
        ProcessRun(
            argv: ["/bin/sh", "-c", #"pwd; echo "$KELP_REMOTE_HOST $KELP_REMOTE_PATH""#], cwd: repo.path + "/src"))
    let real = try #require(Paths.real(there))
    #expect(ran.stdout == (Paths.real(NSHomeDirectory()) ?? NSHomeDirectory()) + "\nbox \(real)/src\n")
    #expect(!ran.stdout.contains(repo.path))
}

/// A remote workspace's agent menus offer what its host has, as its login shell finds the commands.
@Test func aHostSaysWhichAgentsItHas() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (_, workspace, _) = try await remoteProject(c)
    let found = try await c.call(
        HostCommands(
            worktreeId: workspace.id, commands: ["sh", "/usr/bin/true", "no-such-agent-\(UUID().uuidString.prefix(6))"])
    )
    #expect(Set(found) == ["sh", "true"])
}

/// A remote project's branch gets a worktree of its own on its host, beside the project's folder, with a stand-in here
/// its git and agents go through; removed, the folder goes aside on the host, the branch and the stand-in with it.
@Test func aRemoteProjectsBranchGetsAWorktreeOnItsHost() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (repo, _, there) = try await remoteProject(c)
    let made = try await c.call(WorktreeCreate(repoId: repo.id, branch: "feature/x"))
    let standIn = made.worktree.path, onHost = try #require(Paths.real(there)) + "-worktrees/feature-x"
    #expect(d.remotes.of(standIn)?.path == onHost)
    #expect(try Git.run(["branch", "--show-current"], cwd: onHost, remotes: .none) == "feature/x\n")
    #expect(try Git.run(["branch", "--show-current"], cwd: standIn, remotes: d.remotes) == "feature/x\n")
    try "new\n".write(toFile: onHost + "/n.txt", atomically: true, encoding: .utf8)
    #expect(try await c.call(GitStatus(id: made.worktree.id)).map(\.path) == ["n.txt"])
    try FileManager.default.removeItem(atPath: onHost + "/n.txt")
    _ = try await c.call(WorktreeRemove(id: made.worktree.id))
    #expect(!FileManager.default.fileExists(atPath: onHost) && !FileManager.default.fileExists(atPath: standIn))
    #expect(!Git.branchExists(there, "feature/x", remotes: .none))
    #expect(try await c.call(WorktreeList(repoId: repo.id)).count == 1)
}

/// On a host too, a new branch starts from origin's `main` as last fetched there when the host's own is only behind it.
@Test func aRemoteProjectsBranchStartsFromTheNewerBase() async throws {
    _ = localSSH
    let (d, c, _) = try daemon()
    defer { d.stop() }
    let (repo, _, there) = try await remoteProject(c)
    func git(_ args: [String]) throws -> String { try Git.line(args, cwd: there, remotes: .none) }
    let newer = try git(["commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "theirs"])
    for args in [
        ["update-ref", "refs/remotes/origin/main", newer], ["config", "remote.origin.url", "/nowhere"],
        ["config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*"],
        ["config", "branch.main.remote", "origin"], ["config", "branch.main.merge", "refs/heads/main"]
    ] { _ = try git(args) }
    let made = try await c.call(WorktreeCreate(repoId: repo.id, branch: "fresh"))
    #expect(try Git.line(["rev-parse", "HEAD"], cwd: made.worktree.path, remotes: d.remotes) == newer)
    #expect(try git(["for-each-ref", "--format=%(upstream)", "refs/heads/fresh"]).isEmpty)
}

/// A chat moved to its project's copy on a server and back: each time its branch's commits, its uncommitted changes and
/// new files go into a new worktree there, an agent there goes on from a brief, and the chat it came from pauses. A
/// project that isn't a copy is refused.
@Test func aChatMovesToItsProjectsCopyOnAServerAndBack() async throws {
    _ = localSSH
    let agent = AgentManifest(id: "claude-like", name: "Agent", command: "/bin/bash", args: ["-c", "sleep 30", "x"])
    let (d, c, _) = try daemon(agents: [agent])
    defer { d.stop() }
    let here = try makeRepo()
    let local = try await c.call(RepoAdd(path: here))
    let clone = tmp().path
    try Git.run(["clone", "-q", here, clone], cwd: "/", remotes: .none)
    let remote = try await c.call(RepoAddRemote(host: "box", path: clone))
    let made = try await c.call(WorktreeCreate(repoId: local.id, branch: "fix", setup: false))
    let wt = made.worktree.path
    try "two\n".write(toFile: wt + "/b.txt", atomically: true, encoding: .utf8)
    try Git.run(["add", "b.txt"], cwd: wt, remotes: .none)
    try Git.run(["-c", "user.name=t", "-c", "user.email=t@x", "commit", "-qm", "b"], cwd: wt, remotes: .none)
    try "changed\n".write(toFile: wt + "/a.txt", atomically: true, encoding: .utf8)
    try "new\n".write(toFile: wt + "/n.txt", atomically: true, encoding: .utf8)
    let chat = try await c.call(SessionCreate(worktreeId: made.worktree.id, agent: "claude-like"))

    let there = try await c.call(SessionMoveAcross(id: chat.id, repoId: remote.id))
    let moved = try #require(d.remotes.of(there.cwd)?.path)
    #expect(moved.hasSuffix("-worktrees/fix"))
    for (file, text) in [("a.txt", "changed\n"), ("b.txt", "two\n"), ("n.txt", "new\n")] {
        #expect(try String(contentsOfFile: moved + "/" + file, encoding: .utf8) == text, "\(file)")
    }
    #expect(d.sessions.existing(chat.id) == nil, "the chat here paused")
    #expect(
        FileManager.default.fileExists(atPath: try #require(Paths.real(clone)) + "/.git/kelp-handoff/\(chat.id).md"))

    try "back\n".write(toFile: moved + "/a.txt", atomically: true, encoding: .utf8)
    let back = try await c.call(SessionMoveAcross(id: there.id, repoId: local.id))
    #expect(try back.cwd != wt && String(contentsOfFile: back.cwd + "/a.txt", encoding: .utf8) == "back\n")
    #expect(try Git.run(["branch", "--show-current"], cwd: back.cwd, remotes: .none) == "fix-2\n", "fix is taken here")

    let stranger = try makeRepo()   // every makeRepo starts from one first commit: this one gets its own
    try Git.run(["commit", "-q", "--amend", "-m", "other"], cwd: stranger, remotes: .none)
    let other = try await c.call(RepoAdd(path: stranger))
    await expectRefusal(says: "isn't a copy of this project") {
        _ = try await c.call(SessionMoveAcross(id: back.id, repoId: other.id))
    }
    for id in [there.id, back.id] { _ = try await c.call(SessionKill(id: id)) }
}
