import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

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
