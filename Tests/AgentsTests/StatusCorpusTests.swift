import Core
import Foundation
import Testing

@testable import Agents

/// A hookless agent's borders and a spinner with no words around it start no turn: a welcome box before any input, a
/// redrawn frame after it.
@Test func bordersAndSpinnersWithoutWordsStartNothing() throws {
    let aider = try #require(AgentManifest.presets.first { $0.id == "aider" })
    var d = StatusDetector(manifest: aider)
    let t0 = Date()
    d.output("╭──────────────╮\r\n│ >            │\r\n╰──────────────╯", at: t0)
    d.input(at: t0.addingTimeInterval(1))
    d.output("│ ⠙ │", at: t0.addingTimeInterval(3.5))
    d.tick(at: t0.addingTimeInterval(8))
    #expect(d.status == .idle)
}

/// Grok is read off its screen when it never heard that Kelp takes its reports. Its title then says that it asks, for as
/// long as it does; the clock it draws meanwhile has pushed the question out of the last lines by the time it counts as
/// quiet. Recorded over a command, over one in a terminal without focus, where the warning blinks, over a plan and over a
/// question of its own.
@Test(arguments: [
    ["⚠ Action required - ⠧ - Write down every finding… - Look at the upload queue - grok"],
    [
        "⚠ Action required - ⠧ - Write down every finding… - Look at the upload queue - grok",
        "⠧ - Write down every finding… - Look at the upload queue - grok"
    ],
    ["⠧ - Running Plan: Exit - Look at the upload queue - grok"],
    ["⠧ - Waiting for answers: What should happen to a file that keeps … - Look at the upload queue - grok"]
]) func groksTitleSaysThatItAsks(titles: [String]) throws {
    let grok = try #require(AgentManifest.presets.first { $0.id == "grok" })
    let question = "Auto-review couldn't review this action.\u{1B}[25;3H┃  2 \u{1B}[1m(●) Yes, proceed"
    // 25 a second, each title for half a second; a blinking one is off as it counts as quiet, and at the end.
    let clock = (0..<100).map { frame in
        "\u{1B}[?2026h\u{1B}[14;5H◆ \u{1B}[14;34H7\u{1B}[14;67H1\u{1B}[0m"
            + "\u{1B}]0;\(titles[frame / 13 % titles.count])\u{07}\u{1B}[?2026l"
    }
    let t0 = Date()
    var d = StatusDetector(manifest: grok)
    d.input(at: t0)
    d.output(question, at: t0)
    for (frame, text) in clock.enumerated() {
        d.output(text, at: t0.addingTimeInterval(Double(frame + 1) / 25))
        d.tick(at: t0.addingTimeInterval(Double(frame + 1) / 25))
    }
    #expect(d.status == .waiting && d.source.hasSuffix("its title says it asks"))
    // Read again by the next kelpd, after an update.
    var next = StatusDetector(manifest: grok)
    next.adopted(.waiting, screen: question + clock.joined(), hooked: false)
    #expect(next.status == .waiting)
    // It is over as soon as the title is another.
    d.input(at: t0.addingTimeInterval(10))
    d.answered(at: t0.addingTimeInterval(10))
    d.output("\u{1B}]0;⠋ - Responding - Look at the upload queue - grok\u{07}", at: t0.addingTimeInterval(15))
    #expect(d.tick(at: t0.addingTimeInterval(16)) == .working)
    d.output("Written down.\u{1B}]0;Look at the upload queue - grok\u{07}", at: t0.addingTimeInterval(17))
    #expect(d.tick(at: t0.addingTimeInterval(21)) == .done)
}

/// Muse's question about a new folder is known for one, so no prompt is typed into it.
@Test func musesTrustQuestionIsKnown() {
    #expect(
        StartupQuestion.trustAsked(
            """
            Do you trust this workspace?
            Workspace: /work/shop
            Only trust this workspace when you trust its contents.
            ⟩ 1  Trust and continue
              2  Quit
            """))
}
