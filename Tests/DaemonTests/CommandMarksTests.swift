import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

private let shellManifest = AgentManifest(
    id: Session.shellAgent, name: "Shell", command: "/bin/zsh", args: ["-l"], tracksStatus: false)

private func terminal(_ record: Session = Session(cwd: "/", command: "zsh", agent: Session.shellAgent))
    -> LiveSession.State
{
    LiveSession.State(
        record: record, manifest: shellManifest, logSize: 0, callbacks: .init(),
        trail: .init(history: tmp(), session: "s"))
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
/// command is marked with its line and exit code.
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
}

/// A program's desktop notification (OSC 9, OSC 777) in a terminal is its news: a done report with its line, unread.
/// One in 10 s at most; an agent's are left to its hooks and reports.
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
    var agent = LiveSession.State(
        record: Session(cwd: "/", command: "claude", agent: Session.claudeAgent),
        manifest: AgentManifest(id: Session.claudeAgent, name: "Claude Code", command: "claude"), logSize: 0,
        callbacks: .init(), trail: .init(history: tmp(), session: "a"))
    let agentTold = agent.readNotifications(first, Data(first.utf8), at: t0)
    #expect(!agentTold && agent.record.summary.isEmpty)
}
