import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// `kelp`'s commands run as an agent or the user types them, against this daemon: each flag reaches the field it names,
// and what the command prints and exits with is what the daemon answered.

/// `kelp <args>` from `cwd`, as a terminal of the user's runs it: its exit code and what it printed. Not through
/// `Subprocess`, whose programs this in-process daemon takes for its own; into a file, not a pipe, which a session the
/// daemon forks meanwhile would hold open.
private func kelp(
    _ root: URL, _ args: [String], cwd: String, env more: [String: String] = [:], input: String? = nil
) async throws -> (code: Int32, out: String) {
    let file = root.appendingPathComponent("kelp-\(UUID().uuidString).out")
    FileManager.default.createFile(atPath: file.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: file) }
    let out = try FileHandle(forWritingTo: file), p = Process()
    p.executableURL = URL(fileURLWithPath: try builtProduct("kelp"))
    p.arguments = args
    p.currentDirectoryURL = URL(fileURLWithPath: cwd)
    var env = ProcessInfo.processInfo.environment
    env["KELP_SESSION"] = nil
    env["KELP_HOME"] = root.path   // its socket: never Kelp's own daemon
    p.environment = env.merging(more) { $1 }
    (p.standardOutput, p.standardError) = (out, out)
    let exited = AsyncStream<Void> { done in p.terminationHandler = { _ in done.finish() } }
    let typed = Pipe()
    if input != nil { p.standardInput = typed }
    try p.run()
    try out.close()
    if let input {
        try typed.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try typed.fileHandleForWriting.close()
    }
    for await _ in exited {}
    return (p.terminationStatus, try String(contentsOf: file, encoding: .utf8))
}

/// `kelp session new`: the command, title and workspace it's given; `--wait` exits with the command's code, as
/// `kelp wait --for exited` does, and a wait whose timeout runs out exits 124.
@Test func kelpSessionNewAndWaitPassTheirFlagsOn() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await workspace(w, "feat/cli")
    let made = try await kelp(
        w.root, ["session", "new", "--cmd", "cat", "--title", "Tail", "--worktree", String(wt.id.prefix(8))],
        cwd: w.repo.path)
    #expect(made.code == 0, "\(made.out)")
    let tail = try #require(try await w.c.call(SessionList()).first { $0.title == "Tail" }, "\(made.out)")
    #expect(tail.worktreeId == wt.id && tail.argv.last == "cat", "\(tail.argv)")
    let waited = try await kelp(w.root, ["session", "new", "--cmd", "exit 3", "--wait"], cwd: wt.path)
    #expect(waited.code == 3, "\(waited.out)")
    let ended = try #require(try await w.c.call(SessionList()).first { $0.argv.last == "exit 3" })
    #expect(waited.out.contains(ended.id) && ended.worktreeId == wt.id)   // the folder's workspace, none given
    let again = try await kelp(
        w.root, ["wait", String(ended.id.prefix(8)), "--for", "exited", "--timeout", "10s"], cwd: "/")
    #expect(again.code == 3 && again.out.contains("exited"), "\(again.out)")
    // A timeout isn't a command that failed: 124, as timeout(1) exits.
    let late = try await kelp(
        w.root, ["wait", String(tail.id.prefix(8)), "--for", "exited", "--timeout", "1s"], cwd: "/")
    #expect(late.code == 124 && late.out.contains("timed out"), "\(late.out)")
}

/// `--effort` reaches the agent as its own arguments; without it the agent gets none, so its own setting holds.
@Test func kelpSessionNewPassesTheEffortOn() async throws {
    let agent = AgentManifest(id: "thinker", name: "Thinker", command: "/bin/cat", effortArgs: ["low": ["-u"]])
    let w = try await world(agents: [agent])
    defer { w.d.stop() }
    let wt = try await workspace(w, "feat/effort")
    for (title, words) in [("Low", ["--effort", "low"]), ("Own", [])] {
        let made = try await kelp(
            w.root, ["session", "new", "--agent", "thinker", "--title", title] + words, cwd: wt.path)
        #expect(made.code == 0, "\(made.out)")
        let session = try #require(try await w.c.call(SessionList()).first { $0.title == title }, "\(made.out)")
        #expect(session.argv.contains("-u") == !words.isEmpty, "\(session.argv)")
    }
}

/// `kelp wait --for prompt` in a terminal: once the command sent there ended, with its exit code, never the code of the
/// one before (a prompt read late doesn't end it: `aSentLineIsPendingUntilThePromptAfterItsCommand`); `--for quiet`
/// once nothing was printed for that long. A chat has no shell prompt to wait for.
@Test(.timeLimit(minutes: 5)) func kelpWaitForPromptExitsWithTheCommandsCode() async throws {
    let home = tmp()   // the terminal runs the daemon's $SHELL, zsh or bash, as Kelp's terminals do
    let chat = AgentManifest(id: "chat", name: "Chat", command: "/bin/cat")
    let w = try await world(agents: [chat])
    defer { w.d.stop() }
    let t = try await w.c.call(SessionCreate(cwd: home.path, agent: Session.shellAgent)), id = String(t.id.prefix(8))
    // What the session showed after a wait, for a run that ends otherwise than expected.
    func seen() async throws -> String {
        let now = try await w.c.call(SessionList()).first { $0.id == t.id }
        let screen = try await w.c.call(SessionRead(id: t.id, bytes: 400)).debugDescription
        return "lineSent \(now?.lineSent == true), last \(String(describing: now?.shellCommand)), screen \(screen)"
    }
    func run(_ line: String) async throws -> (code: Int32, out: String) {
        _ = try await w.c.call(SessionSend(id: t.id, text: line, enter: true))
        return try await kelp(w.root, ["wait", id, "--for", "prompt", "--timeout", "90s"], cwd: "/")
    }
    let failed = try await run("sleep 1; (exit 3)"), afterFailed = try await seen()
    #expect(failed.code == 3 && failed.out.contains("prompt"), "\(failed.out) \(afterFailed)")
    let next = try await run("(exit 5)"), afterNext = try await seen()
    #expect(next.code == 5, "\(next.out) \(afterNext)")   // not 3, the one before's, the last as the wait began
    _ = try await w.c.call(SessionSend(id: t.id, text: "echo a; sleep 1; echo b; sleep 30", enter: true))
    let started = Date()
    let quiet = try await kelp(w.root, ["wait", id, "--for", "quiet=2s", "--timeout", "90s"], cwd: "/")
    #expect(quiet.code == 0 && quiet.out.contains("quiet"), "\(quiet.out)")
    #expect(Date().timeIntervalSince(started) >= 3)   // "b" a second in, then two quiet seconds
    let c = try await w.c.call(SessionCreate(cwd: home.path, agent: "chat"))
    let none = try await kelp(
        w.root, ["wait", String(c.id.prefix(8)), "--for", "prompt", "--timeout", "5s"], cwd: "/")
    #expect(none.code != 0 && none.out.contains("only a terminal"), "\(none.out)")
}

/// `kelp client`: lets a program into the project named, or the one here, and prints its token; the program's own `kelp`
/// is the client from then on, until it's taken back.
@Test func kelpClientLetsAProgramInAndItsOwnKelpCallsAreItsOwn() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let made = try await kelp(w.root, ["client", "create", "bot", "--repo", w.repo.name.uppercased()], cwd: "/")
    let lines = made.out.split(separator: "\n").map(String.init)
    #expect(made.code == 0 && lines.count == 2 && lines.first == "Token, shown once:", "\(made.out)")
    let token = [ClientAuth.variable: try #require(lines.last)]
    let here = try await kelp(w.root, ["client", "create", "here"], cwd: w.repo.path)
    #expect(here.code == 0, "\(here.out)")
    let all = try await w.c.call(ClientList())
    #expect(all.map(\.name) == ["bot", "here"] && all.allSatisfy { $0.repos == [w.repo.id] })

    let its = try await kelp(
        w.root, ["session", "new", "--cmd", "cat", "--title", "Its"], cwd: w.repo.path, env: token)
    #expect(its.code == 0, "\(its.out)")
    #expect(try await w.c.call(SessionList()).first { $0.title == "Its" }?.origin == "client:" + all[0].id)
    let list = try await kelp(w.root, ["client", "list"], cwd: "/", env: token)
    #expect(list.code != 0 && list.out.contains("is a background client"), "\(list.out)")

    #expect(try await kelp(w.root, ["client", "revoke", String(all[0].id.prefix(8))], cwd: "/").code == 0)
    let after = try await kelp(w.root, ["session", "list"], cwd: "/", env: token)
    #expect(after.code != 0 && after.out.contains("No background client has this token"), "\(after.out)")
}

/// `kelp report` inside a session: its state, message and progress land on that session's row.
@Test func kelpReportSaysWhatTheSessionItRunsInIsDoing() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let kelp = try builtProduct("kelp")
    let s = try await w.c.call(
        SessionCreate(
            cwd: w.root.path,
            command: "\(ShellQuote.word(kelp)) report working Migrating the database --progress 40; cat"))
    #expect(
        try await waitFor(10) {
            try await w.c.call(SessionList()).first { $0.id == s.id }.map {
                $0.status == .working && $0.summary == "Migrating the database" && $0.progress == 40
            } == true
        })
}

/// What acts on the workspace the folder is in: a comment on lines of a file, a note; and settings, set and read back.
@Test func kelpCommentNoteAndSettingsReachTheirFields() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await workspace(w, "feat/notes")
    let added = try await kelp(w.root, ["comment", "add", "a.txt", "2-3", "this", "needs", "a", "test"], cwd: wt.path)
    #expect(added.code == 0, "\(added.out)")
    let comment = try #require(try await w.c.call(CommentList(id: wt.id)).first, "\(added.out)")
    #expect(comment.file == "a.txt" && comment.startLine == 2 && comment.endLine == 3)
    #expect(comment.text == "this needs a test" && comment.author == nil)   // the user's: no session
    #expect(try await kelp(w.root, ["worktree", "note", "halfway", "there"], cwd: wt.path).code == 0)
    #expect(try await w.c.call(WorktreeList()).first { $0.id == wt.id }?.note == "halfway there")
    #expect(try await kelp(w.root, ["settings", "set", "editor.fontSize", "15"], cwd: "/").code == 0)
    #expect(try await w.c.call(SettingsGet())["editor.fontSize"] == .int(15))
    #expect(
        try await kelp(w.root, ["settings", "get", "editor.fontSize"], cwd: "/").out.trimmingCharacters(
            in: .whitespacesAndNewlines) == "15")
}

/// `kelp call`: a method by its name, its params as they're typed, its result printed as JSON; params that aren't an
/// object are refused before the daemon is asked.
@Test func kelpCallSendsAnyMethodByItsName() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    let set = try await kelp(w.root, ["call", "settings.set", #"{"key":"editor.fontSize","value":17}"#], cwd: "/")
    #expect(set.code == 0, "\(set.out)")
    #expect(try await w.c.call(SettingsGet())["editor.fontSize"] == .int(17))
    // Not for a terminal, so on one line.
    let read = try await kelp(w.root, ["call", "settings.get"], cwd: "/")
    #expect(read.code == 0 && read.out.contains(#""editor.fontSize":17"#) && read.out.split(separator: "\n").count == 1)
    let bare = try await kelp(w.root, ["call", "settings.set", "17"], cwd: "/")
    #expect(bare.code == 1 && bare.out.contains("JSON object"), "\(bare.out)")
    let unknown = try await kelp(w.root, ["call", "no.such.method"], cwd: "/")
    #expect(unknown.code == 1 && unknown.out.hasPrefix("error:"), "\(unknown.out)")
}

/// A command line kelp can't read changes nothing: `--help` prints the command's lines, and a typo, an unknown flag or
/// a wrong value exits 2 with them. No session is made.
@Test func aCommandLineKelpCantReadChangesNothing() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let rows: [(words: [String], code: Int32, says: String)] = [
        (["session", "new", "--cmd", "cat", "--help"], 0, "session stop <session>"),
        (["session", "new", "--cmd", "cat", "--splt", "down"], 2, "kelp: session has no --splt"),
        (["session", "new", "--cmd", "cat", "--split", "left"], 2, "kelp: --split is right or down"),
        (["session", "new", "--agent", "claude", "--effort", "hgih"], 2, "kelp: --effort is low, medium, high"),
        (["sesion", "new", "--cmd", "cat"], 2, "kelp: no command “sesion”\nusage:\nsession new"),
        (["session", "nwe", "--cmd", "cat"], 2, "kelp: no command “session nwe”\nusage:\nsession new")
    ]
    for row in rows {
        let ran = try await kelp(w.root, row.words, cwd: w.repo.path)
        #expect(ran.code == row.code && ran.out.contains(row.says), "\(row.words): \(ran.out)")
        #expect(try await w.c.call(SessionList()).isEmpty, "\(row.words)")
    }
}

/// `kelp session new` runs in the folder it's asked from, below its workspace's own; `session list` lists that
/// workspace's sessions (`--all`: every one), and `session stop` ends them, finding every one first.
@Test func kelpSessionsRunInTheirFolderAndStopByTheList() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await workspace(w, "feat/web"), other = try await workspace(w, "feat/api")
    let web = URL(fileURLWithPath: wt.path).appendingPathComponent("web")
    try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
    let tail = try await kelp(w.root, ["session", "new", "--cmd", "cat", "--title", "Tail"], cwd: web.path)
    let api = try await kelp(w.root, ["session", "new", "--cmd", "cat", "--title", "API"], cwd: other.path)
    #expect(tail.code == 0 && api.code == 0, "\(tail.out) \(api.out)")
    let all = try await w.c.call(SessionList())
    let a = try #require(all.first { $0.title == "Tail" }), b = try #require(all.first { $0.title == "API" })
    #expect(Paths.realNearest(a.cwd) == Paths.realNearest(web.path) && a.worktreeId == wt.id, "\(a.cwd)")
    #expect(Paths.realNearest(b.cwd) == Paths.realNearest(other.path))   // its workspace's own folder, as before
    let here = try await kelp(w.root, ["session", "list"], cwd: web.path)
    #expect(here.out.contains(a.id) && !here.out.contains(b.id), "\(here.out)")
    let every = try await kelp(w.root, ["session", "list", "--all"], cwd: web.path)
    #expect(every.out.contains(a.id) && every.out.contains(b.id))
    let wrong = try await kelp(w.root, ["session", "stop", String(a.id.prefix(8)), "zzzz"], cwd: "/")
    #expect(wrong.code == 3 && wrong.out.hasPrefix("no session zzzz:\n  \(a.id.prefix(8))  Tail · "), "\(wrong.out)")
    #expect(try await w.c.call(SessionList()).allSatisfy { $0.status != .exited })   // a wrong one stops none
    let stopped = try await kelp(w.root, ["session", "stop", String(a.id.prefix(8)), String(b.id.prefix(8))], cwd: "/")
    #expect(stopped.code == 0, "\(stopped.out)")
    #expect(try await waitFor(10) { try await w.c.call(SessionList()).allSatisfy { $0.status == .exited } })
}

/// `kelp wait --for url` prints the first local address the session prints, as a dev server does.
@Test func kelpWaitsForADevServersAddress() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let made = try await kelp(
        w.root, ["session", "new", "--cmd", "sleep 1; echo '  Local:   http://0.0.0.0:5173/'; cat", "--title", "Dev"],
        cwd: w.repo.path)
    let dev = try #require(try await w.c.call(SessionList()).first { $0.title == "Dev" }, "\(made.out)")
    let url = try await kelp(w.root, ["wait", String(dev.id.prefix(8)), "--for", "url", "--timeout", "30s"], cwd: "/")
    #expect(url.code == 0 && url.out == "http://localhost:5173/\n", "\(url.out)")
}

/// `kelp run` names a command the app doesn't have, with the ones it could be, and exits 3; with no app, it and
/// `kelp open` fail, as nothing happened. `--version` says this kelp's version and its service's.
@Test func kelpSaysWhenNothingHappened() async throws {
    let w = try await world()
    defer { w.d.stop() }
    for words in [["run", "view.zoom"], ["open", "a.txt"]] {
        let none = try await kelp(w.root, words, cwd: w.repo.path)
        #expect(none.code == 1 && none.out.contains("The Kelp app isn't running"), "\(none.out)")
    }
    let commands = [("view.zoom", "Zoom"), ("view.paneLeft", "Pane Left"), ("git.commit", "Commit")]
    _ = try await w.c.call(UIPublish(state: ShownUI(commands: commands.map { ShownUI.Item(id: $0.0, title: $0.1) })))
    let typo = try await kelp(w.root, ["run", "view.zom"], cwd: w.repo.path)
    #expect(typo.code == 3 && typo.out == "no command view.zom:\n  view.zoom  Zoom\n  view.paneLeft  Pane Left\n")
    #expect(try await kelp(w.root, ["run", "view.zoom"], cwd: w.repo.path).code == 0)
    let version = try await kelp(w.root, ["--version"], cwd: "/").out.split(separator: "\n")
    #expect(version.count == 2 && version[0] == "kelp dev build" && version[1].hasPrefix("service "), "\(version)")
}

/// A session is its id or its title, in any case. A title is looked for first among the running sessions of the
/// caller's workspace, then among all; one several share is refused with each of them listed, to be named by id.
/// `terminal key` presses keys by name.
@Test func kelpFindsASessionByItsTitleAndPressesKeysByName() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w), other = try await workspace(w, "feat/elsewhere")
    for (title, folder) in [("Unit tests", wt.path), ("Build", wt.path), ("Build", wt.path), ("Build", other.path)] {
        #expect(try await kelp(w.root, ["session", "new", "--cmd", "cat", "--title", title], cwd: folder).code == 0)
    }
    let all = try await w.c.call(SessionList())
    let tests = try #require(all.first { $0.title == "Unit tests" })
    let builds = all.filter { $0.title == "Build" && $0.worktreeId == wt.id }
    let sent = try await kelp(w.root, ["terminal", "send", "unit TESTS", "hello"], cwd: "/")
    #expect(sent.code == 0, "\(sent.out)")
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: tests.id)).contains("hello") })
    // Two running here, one elsewhere: from here, and from no workspace, it's more than one.
    for folder in [wt.path, "/"] {
        let twice = try await kelp(w.root, ["wait", "build"], cwd: folder)
        #expect(twice.code == 3 && twice.out.hasPrefix("“build” is the title of more than one session:"))
        #expect(all.filter { $0.title == "Build" }.allSatisfy { twice.out.contains("  \($0.id.prefix(8))  Build · ") })
    }
    // One of this workspace's ends: the one still running here is meant from here; elsewhere it's still three.
    #expect(try await kelp(w.root, ["session", "stop", builds[0].id], cwd: "/").code == 0)
    #expect(
        try await waitFor(10) { try await w.c.call(SessionList()).first { $0.id == builds[0].id }?.status == .exited })
    #expect(try await kelp(w.root, ["terminal", "send", "build", "again"], cwd: wt.path).code == 0)
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: builds[1].id)).contains("again") })
    let theirs = try #require(all.first { $0.title == "Build" && $0.worktreeId == other.id })
    #expect(try await kelp(w.root, ["terminal", "send", "build", "there"], cwd: other.path).code == 0)   // its own
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: theirs.id)).contains("there") })
    #expect(try await kelp(w.root, ["wait", "build"], cwd: "/").code == 3)   // from no workspace, still all of them
    #expect(try await kelp(w.root, ["terminal", "key", "Unit tests", "ctrl+c"], cwd: "/").code == 0)
    let ended = try await kelp(w.root, ["wait", "unit tests", "--for", "exited", "--timeout", "20s"], cwd: "/")
    #expect(ended.out.hasPrefix("exited"), "\(ended.out)")   // cat ended by the Ctrl+C it got
    let bad = try await kelp(w.root, ["terminal", "key", builds[1].id, "ctrl+c", "hyper+x"], cwd: "/")
    #expect(bad.code == 2 && bad.out.hasPrefix("kelp: no key “hyper+x”"))
    #expect(try await w.c.call(SessionList()).first { $0.id == builds[1].id }?.status != .exited)   // none pressed
}

/// `terminal read --screen` is what a full-screen program shows now, read from its history in a terminal of its size;
/// a plain read is still the tail it printed, cursor moves and all. Once it ended, its screen still reads from its log.
@Test func aScreenReadShowsAFullScreenProgramsGridNotItsTail() async throws {
    let w = try daemon()
    defer { w.d.stop() }
    // On the main screen, then on the alternate one: a row written and half written over, one at row 5, column 10.
    let program = #"printf 'before\n\033[?1049h\033[2J\033[Hold row\033[5;10Hmiddle\033[1;1Hnew'; exec cat"#
    let s = try await w.c.call(SessionCreate(cwd: w.root.path, command: program))
    func screen() async throws -> [Substring] {
        let read = try await kelp(w.root, ["terminal", "read", "--screen", s.id], cwd: "/")
        #expect(read.code == 0, "\(read.out)")
        return read.out.split(separator: "\n", omittingEmptySubsequences: false)
    }
    #expect(try await waitFor(10) { try await screen().first == "new row" })
    let grid = try await screen()
    #expect(grid.count > 4 && grid[4] == "         middle", "\(grid)")
    #expect(!grid.contains { $0.contains("before") || $0.contains("old") })
    let tail = try await w.c.call(SessionRead(id: s.id))
    #expect(tail.contains("before") && tail.contains("old row"), "\(tail)")
    #expect(try await kelp(w.root, ["terminal", "key", s.id, "ctrl+c"], cwd: "/").code == 0)
    #expect(try await waitFor(10) { try await w.c.call(SessionList()).first { $0.id == s.id }?.status == .exited })
    let ended = try await screen()   // as it was, with the ^C the terminal echoed after "new"
    #expect(ended.count > 4 && ended[4] == "         middle" && !ended.contains { $0.contains("before") }, "\(ended)")
}

/// `kelp ext reload` waits for the app to load its extensions again, then exits 1 naming each one turned on that
/// failed, and says which wait for the user to allow them (as `kelp ext list` does). A stand-in app answers the reload
/// with each row's extensions. One turned off doesn't fail the reload by its error.
@Test(arguments: [
    (["ok", "new", "off"], 0, "new\twaits for the user to allow it in Kelp (Settings › Extensions)\n"),
    (["ok", "bad"], 1, "bad\terror: no name\n")
])
func kelpExtReloadSaysWhatFailedAndWhatWaits(ids: [String], code: Int32, says: String) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let app = try client(w.root)
    @Sendable func publish(_ loads: Int) async throws {
        let shown = ids.map { id in
            ShownUI.Extension(
                id: id, name: id, enabled: id != "off", builtin: false,
                error: ["bad", "off"].contains(id) ? "no name" : nil, waiting: id == "new" ? true : nil)
        }
        _ = try await app.call(UIPublish(state: ShownUI(extensions: loads == 1 ? [] : shown, extensionLoads: loads)))
    }
    try await publish(1)
    app.onNotification = { method, params in
        guard method == "event.ui", params["id"]?.string == "extensions.reload" else { return }
        Task { _ = try? await publish(2) }
    }
    let reload = try await kelp(w.root, ["ext", "reload"], cwd: w.repo.path)
    #expect(reload.code == code && reload.out == says, "\(reload.out)")
    let list = try await kelp(w.root, ["ext", "list"], cwd: w.repo.path).out
    #expect(list.contains("(waiting to be allowed)") == ids.contains("new"), "\(list)")
}

/// An agent's prompt hook prints what its project was given since, as the agent takes a hook's words, and nothing else.
@Test func aPromptsHookTellsOfTheProjectsPages() async throws {
    let w = try await world(agents: [AgentManifest(id: Session.claudeAgent, name: "Claude", command: "cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let chat = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: Session.claudeAgent))
    func hook(_ event: String, _ name: String, more: String = "") async throws -> String {
        try await kelp(
            w.root, ["hook", event], cwd: wt.path, env: ["KELP_SESSION": chat.id],
            input: #"{"hook_event_name":"\#(name)","transcript_path":"/tmp/one.jsonl"\#(more)}"#
        ).out
    }
    let page: JSONValue = .array(["https://tides.example/"])
    _ = try await w.c.call(StateSet(key: GivenPages.key(w.repo.id), value: page))
    #expect(try await hook("done", "Stop").isEmpty)
    // What a subagent of Codex's is there for is its own prompt, and nothing the chat was given is for it.
    let own = #","agent_id":"a","agent_type":"default","prompt":"Look at the tests\nclosely""#
    #expect(try await hook("working", "UserPromptSubmit", more: own).isEmpty)
    #expect(w.d.sessions.existing(chat.id)?.snapshot.subagentTasks == ["a": "Look at the tests"])
    let answer = try await hook("working", "UserPromptSubmit")
    let told = try JSONDecoder().decode(JSONValue.self, from: Data(answer.utf8))
    let words = told["hookSpecificOutput"]?["additionalContext"]?.string
    #expect(words == GivenPages.note([GivenPages.line("https://tides.example/", file: nil)]))
    #expect(try await hook("working", "UserPromptSubmit").isEmpty)
}

/// A yes to a plan goes back to Claude Code through its hook with the plan, or it asks again in its own menu.
@Test func aYesToAPlanGoesBackWithThePlan() async throws {
    let w = try await world(agents: [AgentManifest(id: Session.claudeAgent, name: "Claude", command: "cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let id = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: Session.claudeAgent)).id
    let hook = Task {
        try await kelp(
            w.root, ["hook", "waiting"], cwd: wt.path, env: ["KELP_SESSION": id],
            input: #"{"hook_event_name":"PermissionRequest","tool_name":"ExitPlanMode","tool_input":{"plan":"Three"}}"#
        ).out
    }
    try #require(try await waitFor(10) { w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    #expect(try await w.c.call(SessionChoose(id: id, answer: "allow", question: PlanAsk.question)))
    let told = try JSONDecoder().decode(JSONValue.self, from: Data(try await hook.value.utf8))
    let decision = told["hookSpecificOutput"]?["decision"]
    #expect(decision?["behavior"]?.string == "allow" && decision?["updatedInput"]?["plan"]?.string == "Three")
}
