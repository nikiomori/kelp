import Foundation
import Testing

@testable import Agents

/// A program with no "done" of its own (Codex at its prompt, herdr) ends a turn with idle: that's a finished turn, told as
/// one, and the idle that follows doesn't take it back. Idle before any work, after a question or a stop finished nothing.
@Test func idleAfterWorkIsAFinishedTurn() throws {
    var d = StatusDetector(manifest: try hooklessCodex())
    d.program("idle")
    #expect(d.status == .idle)
    d.program("working")
    d.program("idle")
    #expect(d.status == .done && d.source == "reported by the program: idle")
    d.program("idle")
    #expect(d.status == .done)
    d.program("clear")
    #expect(d.status == .idle)
    d.program("working")
    d.program("idle", cutShort: true)
    #expect(d.status == .idle)
    d.program("blocked")
    d.program("idle")
    #expect(d.status == .idle)
}

@Test func theStatusSaysWhereItCameFrom() throws {
    let t0 = Date()
    let codex = try hooklessCodex()
    var d = StatusDetector(manifest: codex)
    #expect(d.source == "the start")
    d.input()
    d.output("reading the project files", at: t0)
    #expect(d.source == "screen: it printed words")
    d.tick(at: t0.addingTimeInterval(4))
    #expect(d.source.hasPrefix("screen: quiet for"))
    d.program("blocked")
    #expect(d.source == "reported by the program: blocked")
    d.program("nonsense")   // changes nothing, so it isn't the source either
    #expect(d.source == "reported by the program: blocked")
    d.hook(.done)
    #expect(d.source == "hook: done")
    d.hook(.compacted)
    #expect(d.source == "hook: done")
    d.override(.working)
    #expect(d.source == "set by Kelp")
    d.override(.done, because: "no sign of life for 180 s")
    #expect(d.source == "no sign of life for 180 s")
    d.exited()
    d.override(.working)   // an ended program stays ended
    #expect(d.status == .exited && d.source == "the program ended")
}

/// Quiet is read off the clock that stands still while the Mac sleeps. Nothing here sleeps: if the detector kept the wall
/// clock's time of a line, the time on this one would be years before it, and the agent would never read as quiet.
@Test func quietIsMeasuredOnTheClockThatSleepsWithTheMac() {
    let manifest = AgentManifest(id: "a", name: "A", command: "a")
    var d = StatusDetector(manifest: manifest)
    d.input()
    d.output("it works on something")
    #expect(d.status == .working)
    #expect(d.tick(at: StatusDetector.clock.addingTimeInterval(manifest.quietSeconds + 1)) == .done)
}

/// What ends with no hook to say so doesn't hold a turn open: a memory save running at a Stop read as working for half an hour.
@Test func onlyWorkThatWakesTheAgentHoldsItsTurn() {
    var end = TurnEnd()
    for type in ["memory save", "dream", "auto-mode scan", "MCP task", "cloud session", "something new"] {
        #expect(end.stop([.obj(["type": .string(type), "status": "running"])], goal: nil).0 == .done)
    }
    for type in ["subagent", "workflow", "teammate"] {
        #expect(end.stop([.obj(["type": .string(type), "status": "running"])], goal: nil).0 == .working)
    }
}

/// What a program says about itself (OSC 7501, `kelp report`) and the topic an agent keeps in its terminal title reach a
/// row, a tab and a notification as one plain line: no newline, no mark that turns the text around.
@Test(arguments: [
    ("osc 7501", "Fix\u{202E} login\u{2069} page"),
    ("kelp report", "Fix\u{202E} login\npage"),
    ("terminal title", "✳ Fix\u{200F} login\r\npage")
])
func whatAProgramSaysShowsAsOnePlainLine(source: String, said: String) {
    let shown: String? =
        switch source {
        case "osc 7501":
            ProgramStatus.parse("state=working:msg=" + Data(said.utf8).base64EncodedString()).flatMap {
                if case .report(let report) = $0 { report.msg } else { nil }
            }
        case "kelp report": ProgramStatus.Report(state: "working", msg: said).msg
        default: TerminalTitle.topic(said, names: [])
        }
    #expect(shown == "Fix login page")
}

/// Claude Code's title is the session's name, whatever it mentions; its own name alone, or a path, is none.
@Test(arguments: [
    ("✳ Kelp browser function concepts", "Kelp browser function concepts"),
    ("✳ Claude Code terminal compatibility", "Claude Code terminal compatibility"),
    ("⠂ CI/CD execution time", "CI/CD execution time"),
    ("✳ Claude Code", nil), ("claude", nil), ("Kelp", nil), ("~/projects/shop", nil), ("me@mac:/srv/shop", nil),
    ("/Users/me/shop", nil)
])
func claudesTitleIsTheSessionsName(title: String, topic: String?) {
    #expect(TerminalTitle.topic(title, names: ["claude", "Claude Code", "Kelp"], namesChats: true) == topic)
}
