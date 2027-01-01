import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

private let shellManifest = AgentManifest(
    id: Session.shellAgent, name: "Shell", command: "/bin/zsh", args: ["-l"], tracksStatus: false)

private func terminal(_ record: Session = Session(cwd: "/", command: "zsh", agent: Session.shellAgent))
    -> LiveSession.State
{
    var state = LiveSession.State(
        record: record, manifest: shellManifest, logSize: 0, callbacks: .init(),
        trail: .init(history: tmp(), session: "s"))
    state.marksTag = "kelp"   // the terminal's own tag, as its shell got it
    return state
}

private extension LiveSession.State {
    mutating func hear(_ marks: String..., at now: Date) {
        let text = marks.map { "\u{1B}]133;\($0)\u{07}" }.joined()
        readMarks(text, Data(text.utf8), at: now)
    }
}

private let t0 = Date(timeIntervalSince1970: 1_000_000)

/// A command shows on its tab once it has run 10 s, and its end is news: done or failed, with its exit code.
@Test func aLongCommandShowsFromTenSecondsAndItsEndIsNews() {
    var s = terminal()
    s.startedUp = true
    #expect(s.atRest)
    s.hear("C;aid=kelp;cmdline_url=make%20test", at: t0)
    #expect(s.record.shellCommand?.line == "make test" && s.record.shellCommand?.mark == nil)
    #expect(!s.atRest)   // the tick that marks it at 10 s must run
    let early = s.commandRanLong(at: t0 + 9.9), due = s.commandRanLong(at: t0 + 10),
        again = s.commandRanLong(at: t0 + 11)
    #expect(!early && due && !again && s.record.shellCommand?.mark == .working)
    s.hear("D;2;aid=kelp", "A;aid=kelp", at: t0 + 192)
    #expect(s.record.shellCommand?.mark == .error && s.record.shellCommand?.exit == 2)
    #expect(s.record.shellCommand?.ended == t0 + 192 && s.record.unread)
    s.hear("C;aid=kelp;cmdline_url=ls", at: t0 + 300)   // the next command: the last one's news is over
    #expect(!s.record.unread && s.record.shellCommand?.line == "ls")
}

/// A line sent to the shell is pending (`Session.lineSent`, what `kelp wait --for prompt` waits on) until the prompt
/// after a command: a prompt the shell drew before the line arrived, read only after it was sent, doesn't end it.
@Test func aSentLineIsPendingUntilThePromptAfterItsCommand() {
    var s = terminal()
    s.hear("C;aid=kelp;cmdline_url=false", "D;3;aid=kelp", at: t0)
    s.sentLine()
    s.hear("A;aid=kelp", "B;aid=kelp", at: t0 + 1)   // the last command's prompt, read late
    #expect(s.record.lineSent == true)
    s.hear("C;aid=kelp;cmdline_url=make", at: t0 + 2)
    #expect(s.record.lineSent == true)   // started, not ended
    s.hear("D;5;aid=kelp", "A;aid=other", at: t0 + 3)   // a prompt with another tag (ssh inside) isn't the shell's
    #expect(s.record.lineSent == true)
    s.hear("A;aid=kelp", at: t0 + 3)
    #expect(s.record.lineSent == nil && s.record.shellCommand?.exit == 5)
}

/// A command that ends within 10 s marks nothing, and neither does one you stopped (⌃C), so nothing blinks.
@Test(arguments: [("D;0;aid=kelp", 3.0), ("D;130;aid=kelp", 60)])
func aShortOrStoppedCommandIsNoNews(end: String, after: Double) {
    var s = terminal()
    s.hear("C;aid=kelp;cmdline_url=sleep%203", at: t0)
    if after >= 10 { _ = s.commandRanLong(at: t0 + 10) }
    s.hear(end, at: t0 + after)
    let marked = s.commandRanLong(at: t0 + after + 10)
    #expect(s.record.shellCommand?.mark == nil && !s.record.unread && !marked)
}

/// A shell inside (ssh to a host whose shell marks its commands too) doesn't start or end the command Kelp's shell ran.
@Test func anotherShellsMarksAreLeftAlone() {
    var s = terminal()
    s.hear("C;cmdline_url=ls", at: t0)
    #expect(s.record.shellCommand == nil)
    s.hear("C;aid=kelp;cmdline_url=ssh%20devbox", at: t0)
    s.hear("D;1", "C;cmdline_url=make", at: t0 + 30)
    #expect(s.record.shellCommand?.line == "ssh devbox" && s.record.shellCommand?.ended == nil)
}

/// A program that said it was working (OSC 7501) or a progress bar ends with it: the prompt is back.
@Test func aPromptEndsWhatAProgramSaidOfItsWork() {
    var s = terminal()
    s.apply(.init(state: "working", progress: 40))
    s.record.subagents = ["sub/1": ""]
    _ = s.sync()
    #expect(s.record.status == .working)
    s.hear("A;aid=kelp", at: t0)
    _ = s.sync()
    #expect(s.record.status == .idle && s.record.progress == nil && s.record.subagents == nil)
}

/// A command still running in a terminal that a new kelpd took over still gets its mark at 10 s.
@Test func aRunningCommandIsTimedAcrossAnUpdate() {
    var record = Session(cwd: "/", command: "zsh", agent: Session.shellAgent)
    record.shellCommand = ShellCommand(line: "make", started: t0)
    var s = terminal(record)
    let due = s.commandRanLong(at: t0 + 10)
    #expect(due && s.record.shellCommand?.mark == .working)
}

/// A terminal is named after what runs in it: its command once it has run a second and while its mark shows, else the
/// folder its shell waits in. A name given by hand stays.
@Test func aTerminalIsNamedAfterWhatRunsInIt() {
    var record = Session(cwd: "/", command: "zsh", agent: Session.shellAgent)
    record.pid = getpid()   // the folder is read off the shell's process: this one's, here
    var s = terminal(record)
    let cwd = FileManager.default.currentDirectoryPath
    let here = cwd == NSHomeDirectory() ? "~" : (cwd as NSString).lastPathComponent
    s.hear("A;aid=kelp", at: t0)
    #expect(s.record.title == here)
    s.hear("C;aid=kelp;cmdline_url=npm%20run%20dev", at: t0)
    #expect(!s.nameAfterShell(at: t0 + 0.9) && s.record.title == here)   // a quick command never blinks in the tab
    #expect(s.nameAfterShell(at: t0 + 1) && s.record.title == "npm run dev")
    s.hear("D;130;aid=kelp", "A;aid=kelp", at: t0 + 60)   // stopped with ⌃C: its mark goes, and so does its name
    #expect(s.record.title == here)
    s.hear("C;aid=kelp;cmdline_url=make%20test%0A%20%20%26%26%20open%20report.html", at: t0 + 70)
    _ = s.commandRanLong(at: t0 + 80)
    s.hear("D;2;aid=kelp", "A;aid=kelp", at: t0 + 90)   // failed: the name stays with the red mark, first line only
    #expect(s.record.title == "make test")
    s.record.title = "dev server"
    s.record.titleManual = true
    s.hear("C;aid=kelp;cmdline_url=ls", "D;0;aid=kelp", "A;aid=kelp", at: t0 + 100)
    #expect(s.record.title == "dev server")
}

/// Kelp's integration starts a terminal's own zsh or bash on this Mac, and leaves everything else as it is.
@Test func onlyALocalTerminalsShellGetsTheIntegration() {
    let root = tmp()
    var env: [String: String] = [:]
    #expect(ShellIntegration.start(["/bin/zsh", "-l"], shellManifest, env: &env, root: root) == ["/bin/zsh", "-l"])
    #expect(env["ZDOTDIR"] == root.appendingPathComponent("shell/zsh").path)
    let bash = ShellIntegration.start(["/bin/bash", "-l"], shellManifest, env: &env, root: root)
    #expect(bash == ["/bin/bash", "--rcfile", root.appendingPathComponent("shell/kelp.bash").path])
    var untouched: [String: String] = [:]
    let ssh = ["/usr/bin/ssh", "-t", "devbox", "exec $SHELL -l"]
    #expect(ShellIntegration.start(ssh, shellManifest, env: &untouched, root: root) == ssh)
    let agent = AgentManifest(id: "claude", name: "Claude Code", command: "claude")
    #expect(ShellIntegration.start(["/bin/zsh", "-l"], agent, env: &untouched, root: root) == ["/bin/zsh", "-l"])
    #expect(untouched.isEmpty)
}

/// A real zsh and bash, started as Kelp starts a terminal's shell: the user's own startup files still run, and each
/// command is marked with its line and exit code, one that runs only a subshell too.
@Test(.timeLimit(minutes: 1), arguments: ["/bin/zsh", "/bin/bash"])
func aRealShellMarksItsCommands(shell: String) async throws {
    let home = tmp()
    for file in [".zshenv", ".bash_profile"] {
        try "export KELP_TEST_RC=read\nPS1='$ '\n".write(
            to: home.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
    var env = [
        "HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin", "SHELL": shell,
        "BASH_SILENCE_DEPRECATION_WARNING": "1"
    ]
    let manifest = AgentManifest(id: Session.shellAgent, name: "Shell", command: shell, args: ["-l"])
    let argv = ShellIntegration.start([shell, "-l"], manifest, env: &env, root: tmp())
    let ls = try LiveSession(
        record: Session(cwd: home.path, command: shell, agent: Session.shellAgent), manifest: manifest, argv: argv,
        env: env, historyDir: tmp(), cols: 100, rows: 30, callbacks: .init())
    ls.start()
    defer { _ = ls.discard() }
    let command = { ls.snapshot.shellCommand }
    ls.write(Data("[ \"$KELP_TEST_RC\" = read ] || exit 9; false\r".utf8))
    #expect(try await waitFor(20) { command()?.exit == 1 })
    #expect(command()?.line == "[ \"$KELP_TEST_RC\" = read ] || exit 9; false")
    ls.write(Data("echo h\u{E9}llo | cat\r".utf8))
    #expect(try await waitFor(20) { command()?.exit == 0 })
    #expect(command()?.line == "echo h\u{E9}llo | cat")
    ls.write(Data("(exit 5)\r".utf8))   // only a subshell: bash's DEBUG trap sees nothing run in the shell itself
    #expect(try await waitFor(20) { command()?.exit == 5 })
    #expect(command()?.line == "(exit 5)")
    ls.write(Data("cd /usr\r".utf8))   // waiting, the terminal is named after the shell's folder
    #expect(try await waitFor(20) { ls.snapshot.title == "usr" })
    ls.write(Data("sleep 30\r".utf8))   // the ticker names it after its command once it has run a second
    #expect(try await waitFor(20) { ls.tick() && ls.snapshot.title == "sleep 30" })
    ls.write(Data("\u{03}".utf8))
    #expect(try await waitFor(20) { ls.snapshot.title == "usr" })
    _ = ls.change {
        $0.title = "docs"
        $0.titleManual = true
    }
    #expect(ls.snapshot.title == "docs")
    _ = ls.change {
        $0.title = ""
        $0.titleManual = false
    }   // renamed to nothing: named again at once
    #expect(ls.snapshot.title == "usr")
}

/// A terminal on a host starts the host's shell with Kelp's integration from Kelp's folder there: its commands are
/// marked with the terminal's own tag, the login files run once (.profile reads .bashrc), and Kelp's `kelp` there comes
/// first on PATH though .profile and .zprofile set PATH anew. The same terminal on this Mac starts as before. The host
/// is this Mac, through the stand-in ssh, which sends no environment of the terminal's.
@Test(.timeLimit(minutes: 1), arguments: [("/bin/bash", 1), ("/bin/zsh", 0)])
func aHostTerminalsShellMarksItsCommandsAndFindsKelp(shell: String, bashrcReads: Int) async throws {
    _ = localSSH
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let repo = try await c.call(RepoAddRemote(host: "box", path: try makeRepo()))
    let home = tmp(), reset = "PATH=/usr/bin:/bin; export PATH\n"
    let files = [
        ".profile": reset + "[ -z \"$BASH_VERSION\" ] || . \"$HOME/.bashrc\"\n", ".zprofile": reset,
        ".bashrc": "echo read >> \"$HOME/bashrc-reads\"\nPS1='$ '\n", ".zshrc": "PS1='$ '\n"
    ]
    for (name, text) in files {
        try text.write(to: home.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    let session = "h" + ProgramResume.token().prefix(8)
    var env = [
        "HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin", "SHELL": shell,
        "BASH_SILENCE_DEPRECATION_WARNING": "1", "KELP_SESSION": session
    ]
    let manifest = AgentManifest(id: Session.shellAgent, name: "Shell", command: shell, args: ["-l"])
    let argv = try d.sessions.setup.launch([shell, "-l"], cwd: repo.path, manifest: manifest, tmux: nil, env: &env)
    defer { d.sessions.setup.hostBrowser.end(session) }
    let ls = try LiveSession(
        record: Session(cwd: repo.path, command: shell, agent: Session.shellAgent), manifest: manifest, argv: argv,
        env: env, historyDir: tmp(), cols: 100, rows: 30, callbacks: .init())
    ls.start()
    defer { _ = ls.discard() }
    let line = "command -v kelp > \"$HOME/found\"; false"
    ls.write(Data((line + "\r").utf8))
    #expect(try await waitFor(20) { ls.snapshot.shellCommand?.exit == 1 })
    #expect(ls.snapshot.shellCommand?.line == line)
    let dir = try #require(ProcessInfo.processInfo.environment["KELP_HOST_DIR"])
    #expect(String(contentsIfAny: home.appendingPathComponent("found")) == dir + "/bin/kelp\n")
    let reads = String(contentsIfAny: home.appendingPathComponent("bashrc-reads"))
    #expect(reads?.split(separator: "\n").count ?? 0 == bashrcReads)

    var here: [String: String] = [:]
    let mac = try d.sessions.setup.launch([shell, "-l"], cwd: root.path, manifest: manifest, tmux: nil, env: &here)
    let bash = [shell, "--rcfile", root.appendingPathComponent("shell/kelp.bash").path]
    #expect(mac == (shell == "/bin/bash" ? bash : [shell, "-l"]) && here[ShellMarks.tagVariable] != nil)
}

/// A program's desktop notification (OSC 9, 777 or 99) in a terminal is its news: a done report with its line, unread.
/// One in 10 s at most; an agent's are left to its hooks and reports. kitty's may come in parts, in reads of their own.
@Test func aProgramsNotificationIsATerminalsNews() {
    var s = terminal()
    let first = "\u{1B}]9;Build finished\u{07}", next = "\u{1B}]777;notify;Tests;All passed\u{1B}\\"
    let told = s.readNotifications(first, Data(first.utf8), at: t0)
    _ = s.sync()
    #expect(told && s.record.status == .done && s.record.summary == "Build finished" && s.record.unread)
    let tooSoon = s.readNotifications(next, Data(next.utf8), at: t0 + 9)
    #expect(!tooSoon && s.record.summary == "Build finished")
    s.record.unread = false   // seen
    let again = s.readNotifications(next, Data(next.utf8), at: t0 + 10)
    #expect(again && s.record.summary == "All passed" && s.record.unread)
    let part = "\u{1B}]99;i=1:d=0;Deploy\u{1B}\\", last = "\u{1B}]99;i=1:p=body;Deployed to staging\u{1B}\\"
    let partTold = s.readNotifications(part, Data(part.utf8), at: t0 + 20)
    let lastTold = s.readNotifications(last, Data(last.utf8), at: t0 + 20)
    #expect(!partTold && lastTold && s.record.summary == "Deployed to staging")
    var agent = LiveSession.State(
        record: Session(cwd: "/", command: "claude", agent: Session.claudeAgent),
        manifest: AgentManifest(id: Session.claudeAgent, name: "Claude Code", command: "claude"), logSize: 0,
        callbacks: .init(), trail: .init(history: tmp(), session: "a"))
    let agentTold = agent.readNotifications(first, Data(first.utf8), at: t0)
    #expect(!agentTold && agent.record.summary.isEmpty)
}
