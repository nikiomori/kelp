import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A new terminal in a real zsh and bash with Kelp's integration, whose startup files (`rc`) run before the first
/// prompt.
private func shell(_ shell: String, rc: String) throws -> LiveSession {
    let home = tmp()
    for file in [".zshrc", ".bash_profile"] {
        try "PS1='$ '\n\(rc)\n".write(to: home.appendingPathComponent(file), atomically: true, encoding: .utf8)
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
    return ls
}

/// What the terminal showed, without escapes.
private func shown(_ ls: LiveSession) -> String {
    StatusDetector.stripANSI(String(decoding: ls.state.withLock { $0.ring }, as: UTF8.self))
}

private let shells = ["/bin/zsh", "/bin/bash"]

/// A line typed while the startup files run goes in once, at the prompt: sent at once, the terminal echoed it above
/// the prompt and the shell typed it again there.
@Test(.timeLimit(minutes: 1), arguments: shells)
func keysTypedBeforeThePromptGoInOnce(shell sh: String) async throws {
    let ls = try shell(sh, rc: "sleep 1")
    defer { _ = ls.discard() }
    ls.userInput(Data("echo early\r".utf8))
    #expect(try await waitFor(20) { ls.snapshot.shellCommand?.exit == 0 })
    #expect(ls.snapshot.shellCommand?.line == "echo early")
    #expect(shown(ls).components(separatedBy: "echo early").count - 1 == 1, "\(shown(ls))")
}

/// ^C throws away what was typed before the prompt, as at a prompt, and the startup files go on to the end; with
/// nothing typed it stops a startup file that hangs.
/// Limit: in bash that ^C also stops Kelp's script, which reads the startup files: the terminal shows no marks.
@Test(.timeLimit(minutes: 1), arguments: shells)
func ctrlCBeforeThePromptThrowsAwayWhatWasTyped(shell sh: String) async throws {
    let ls = try shell(sh, rc: "sleep 1; export KELP_RC=done")
    defer { _ = ls.discard() }
    for keys in ["false", "\u{03}", "[ \"$KELP_RC\" = done ]\r"] { ls.userInput(Data(keys.utf8)) }
    #expect(try await waitFor(20) { ls.snapshot.shellCommand?.exit != nil })
    #expect(ls.snapshot.shellCommand?.line == "[ \"$KELP_RC\" = done ]")
    #expect(ls.snapshot.shellCommand?.exit == 0)

    let hung = try shell(sh, rc: "/bin/sh -c 'echo hanging; exec \(staysUp)'")
    defer { _ = hung.discard() }
    // Said by the program itself: a ^C before the shell has started it is thrown away, and the program runs on.
    #expect(try await waitFor(10) { shown(hung).contains("hanging") })
    hung.userInput(Data("\u{03}".utf8))
    // What's typed next goes in at once. Not by the marks: ^C in bash's startup files stops Kelp's script too.
    hung.userInput(Data("echo ok-$((1 + 1))\r".utf8))
    #expect(try await waitFor(5) { shown(hung).contains("ok-2") }, "\(shown(hung))")
}

/// A startup file that asks something gets what was typed once it waits, mid-line, for an answer.
@Test(.timeLimit(minutes: 1), arguments: shells)
func aStartupFileThatAsksGetsTheKeys(shell sh: String) async throws {
    let ls = try shell(sh, rc: "printf 'Go on? '; read ans; export KELP_ANS=$ans")
    defer { _ = ls.discard() }
    ls.userInput(Data("y\r".utf8))
    #expect(
        try await waitFor(5) {
            _ = ls.tick()   // as the daemon's ticker does
            return ls.state.withLock { $0.promptReady }
        })
    ls.userInput(Data("[ \"$KELP_ANS\" = y ]\r".utf8))
    #expect(try await waitFor(20) { ls.snapshot.shellCommand?.exit == 0 })
}

/// A startup file that never gets to a prompt gets what was typed after `promptWait`.
@Test func aStartupFileThatHangsGetsTheKeysInTheEnd() throws {
    let hung = try shell("/bin/zsh", rc: "echo starting; \(staysUp)")
    defer { _ = hung.discard() }
    hung.userInput(Data("late".utf8))
    let (now, later) = hung.state.withLock {
        ($0.releaseHeld(), $0.releaseHeld(now: Date() + LiveSession.State.promptWait + 1))
    }
    #expect(now == nil && later == Data("late".utf8))
}

/// How Kilo Code 7.11 starts: these questions and modes, then nothing for seconds, then its screen.
private let kiloSetsUp =
    "\u{1B}[?2031h\u{1B}]10;?\u{7}\u{1B}[>0q\u{1B}[?25l\u{1B}[s\u{1B}[6n\u{1B}P+q4d73\u{1B}\\\u{1B}[?1016$p"
    + "\u{1B}]99;i=opentui-notifications:p=?;\u{1B}\\\u{1B}_Gi=31337,s=1,v=1,a=q,t=d,f=24;AAAA\u{1B}\\\u{1B}[c"
    + "\u{1B}[H\u{1B}]66;w=1; \u{1B}\\\u{1B}[u\u{1B}[?1049h\u{1B}[>4;1m\u{1B}[?2004h\u{1B}[?1000h\u{1B}[14t"

/// OpenCode's field before it has read its models, and the model's name drawn over that.
private let noModels = "Build · No provider selected Connect a provider", itsModel = "\u{1B}[1;9HBig Pickle\u{1B}[K"

/// Qwen Code as it starts, and its field drawn over that.
private let initializes = "Qwen Code\r\n  \u{1B}[38;2;146;146;155m⠧ 正在初始化...\u{1B}[39m", itsField = "\r\u{1B}[K> Ask"

/// An agent Kelp knows is typed to once it drew something, and has models to send it to; any other program once it's
/// quiet.
@Test(
    arguments: [
        ("kilo", "", 10, false), ("kilo", kiloSetsUp, 10, false), ("kilo", kiloSetsUp + "Ask anything", 10, true),
        ("kilo", "Ask anything", 1, false), ("kilo", "", 89, false), ("kilo", "", 91, true), ("mine", "", 3, true),
        ("shell", "", 3, true), ("opencode", noModels, 10, false), ("opencode", noModels + itsModel, 10, true),
        ("qwen", initializes, 10, false), ("qwen", initializes + itsField, 10, true)
    ] as [(String, String, TimeInterval, Bool)])
func anAgentIsTypedToOnceItDrew(agent: String, printed: String, after: TimeInterval, ready: Bool) {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "cat", agent: agent),
        manifest: AgentManifest(id: agent, name: agent, command: "/bin/cat"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    s.ring = Data(printed.utf8)
    let settled = s.settled(quiet: true, size: (80, 24), now: s.started + after)
    #expect(settled == ready && s.startedUp == ready)
}

/// Hermes prints for seconds before its field is there, and loses what is typed until then.
@Test func hermesIsTypedToOnceItHasItsField() {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "cat", agent: "hermes"),
        manifest: AgentManifest(id: "hermes", name: "Hermes", command: "/bin/cat"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    s.ring = Data("Welcome to Hermes Agent!".utf8)
    let early = s.settled(quiet: true, now: s.started + 10)
    s.shown.state = .init(state: "idle")
    let ready = s.settled(quiet: true, now: s.started + 11)
    #expect(!early && ready)
}

/// One that says it rests once its prompt takes words needn't be silent as long. OpenCode says it too early.
@Test(
    arguments: [
        ("claude", "idle", true, 1, true), ("codex", "idle", true, 1, true), ("claude", "idle", true, 0.4, false),
        ("claude", "idle", false, 1, false), ("claude", "working", true, 1, false), ("opencode", "idle", true, 1, false)
    ] as [(String, String, Bool, TimeInterval, Bool)])
func anAgentThatSaysItRestsIsTypedToSooner(
    agent: String, says: String, takesPastes: Bool, after: TimeInterval, ready: Bool
) {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "cat", agent: agent),
        manifest: AgentManifest(id: agent, name: agent, command: "/bin/cat"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    s.ring = Data("Ask anything".utf8)
    s.kept.pasteMode = takesPastes
    let report = "\u{1B}]7501;state=\(says)\u{07}"
    _ = s.readReports(report, Data(report.utf8))
    #expect(s.settled(quiet: false, now: s.started + after) == ready)
}

/// One that prints on and on, or never has a model, is typed to 25 s after it first drew, however long it took to.
@Test(arguments: [("kilo", "Loading", false), ("kilo", noModels, true), ("qwen", initializes, true)])
func anAgentThatIsntReadyIsTypedToInTheEnd(agent: String, printed: String, quiet: Bool) {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "cat", agent: agent),
        manifest: AgentManifest(id: agent, name: agent, command: "/bin/cat"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    s.ring = Data(printed.utf8)
    let ready = [30, 54, 56].map { s.settled(quiet: quiet, size: (80, 24), now: s.started + $0) }
    #expect(ready == [false, false, true])
}
