import AppKit
import Foundation
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Core
@_spi(Window) @testable import KelpKit

// Agents Kelp's going down cut short: what offers to continue them, and how their pane and mark show them.

/// The banner offers all the agents cut short when any is news, once, and nothing when they go on by themselves.
@MainActor @Test func continueAllIsOfferedOnceForAgentsCutShort() {
    let cases: [([String], Set<String>, Bool, [String])] = [
        (["a", "b"], [], false, ["a", "b"]),
        (["a", "b"], ["a", "b"], false, []),   // shown already (a reconnect to the same daemon)
        (["a", "c"], ["a", "b"], false, ["a", "c"]),   // one more cut short: the banner names all again
        (["a"], [], true, []),   // they go on by themselves (the setting)
        ([], [], false, [])
    ]
    for (cut, told, byThemselves, offered) in cases {
        #expect(InterruptedAgents.toOffer(cut, told: told, goOnByThemselves: byThemselves) == offered, "\(cut) \(told)")
    }
}

/// The pane of an agent cut short shows what it printed last, read from its log, without waking it.
@MainActor @Test func aPaneShowsWhatAnAgentCutShortPrintedLast() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
        at: root.appendingPathComponent("history"), withIntermediateDirectories: true)
    try Data("⏺ Writing the migration\r\n  ⎿ Interrupted\r\n".utf8).write(
        to: root.appendingPathComponent("history/s1.log"))
    let shell = Process(), out = Pipe()
    shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
    shell.arguments = ["-c", PaneView.replayCommand("s1", root: root)]
    shell.standardOutput = out
    try shell.run()
    shell.waitUntilExit()
    let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    #expect(shell.terminationStatus == 0 && printed.hasSuffix("⏺ Writing the migration\r\n  ⎿ Interrupted\r\n"))
}

/// The bar under a paused agent says when Kelp closed and offers Continue, for one it cut short; any other paused agent
/// is just paused, with Resume.
@MainActor @Test func theBarOfAnAgentCutShortSaysWhenKelpClosed() {
    var cut = Session(cwd: "/tmp", command: "claude", agent: "claude", status: .paused)
    let paused = PaneView.pausedWords(cut)
    #expect(PaneView.pausedButton(cut) == "Resume")
    cut.interruptedAt = Date(timeIntervalSince1970: 0)
    let words = PaneView.pausedWords(cut)
    #expect(words != paused && words.contains(cut.interruptedAt?.formatted(date: .omitted, time: .shortened) ?? "-"))
    #expect(PaneView.pausedButton(cut) == "Continue")
}

/// The mark of an agent cut short and not looked at yet turns back instead of sleeping.
@MainActor @Test func theMarkOfAnAgentCutShortIsItsOwn() {
    let mark = StatusMark(.row)
    mark.status = .paused
    let asleep = mark.toolTip
    var cut = Session(cwd: "/tmp", command: "claude", agent: "claude", status: .paused, unread: true)
    cut.interruptedAt = Date()
    mark.follow(cut)
    #expect(mark.toolTip != asleep && !mark.isHidden)
}

/// At Kelp's first look at the daemon (a launch, the Mac restarted), an ended terminal's tab stays when it offers Run
/// Again, and goes as any session's that ended while Kelp was closed when it doesn't.
@MainActor @Test(arguments: [(true, true), (false, false)])
func anEndedTerminalsTabStaysAtLaunchOnlyToRunAgain(cut: Bool, kept: Bool) {
    let app = AppModel(builtins: []), workspace = "run-again-\(UUID().uuidString.prefix(6))"
    var ended = Session(worktreeId: workspace, cwd: "/tmp", command: "zsh", agent: Session.shellAgent, status: .exited)
    let at = Date(timeIntervalSince1970: 1_000)
    ended.shellCommand = ShellCommand(line: "npm run dev", started: at, cut: cut ? at + 5 : nil)
    app.sessions = [ended]
    let area = EditorArea(app: app, workspaceId: workspace)
    area.layout.add(TabURI.session(ended.id))
    area.reconcile()
    #expect((area.layout.tab(uri: TabURI.session(ended.id)) != nil) == kept)
}

/// The bar under a terminal whose command Kelp's going down ended names the command and says whether the Mac restarted
/// since; any other ended terminal has no such words, and gets Restart.
@MainActor @Test func theBarOfATerminalCutShortNamesItsCommand() {
    let at = Date(timeIntervalSince1970: 1_000)
    #expect(PaneView.endedWords("npm run dev", at: at, booted: at + 60) == "npm run dev ended when the Mac restarted")
    #expect(PaneView.endedWords("npm run dev", at: at, booted: at - 60) == "npm run dev ended when Kelp closed")
    #expect(PaneView.endedWords("npm run dev", at: at, booted: nil) == "npm run dev ended when Kelp closed")
    var ended = Session(cwd: "/tmp", command: "zsh", agent: Session.shellAgent, status: .exited)
    ended.shellCommand = ShellCommand(line: "npm run dev", started: at, cut: at + 5)
    #expect(PaneView.endedWords(ended)?.hasPrefix("npm run dev ended when ") == true)
    ended.shellCommand?.cut = nil
    #expect(PaneView.endedWords(ended) == nil)
    #expect(PaneView.booted().map { $0 < Date() } == true)
}

/// The bar under an ended session says how it ended, by its exit code: by itself, with an error, crashed by a signal,
/// or stopped by any other (Stop, closing it, ⌃C). A session ended who knows how says only that.
@MainActor
@Test(arguments: [
    (Int?.some(0), "Ended"), (2, "Exited with code 2"), (128, "Exited with code 128"),
    (139, "Crashed: segmentation fault"), (138, "Crashed: bus error"), (134, "Crashed: abort"),
    (133, "Crashed: trace trap"), (132, "Crashed: illegal hardware instruction"),
    (136, "Crashed: floating point exception"), (130, "Stopped"), (129, "Stopped"), (137, "Stopped"),
    (143, "Stopped"), (nil, "Session ended")
])
func theEndedBarSaysHowItEnded(code: Int?, words: String) {
    #expect(PaneView.endingWords(exitCode: code) == words)
}
