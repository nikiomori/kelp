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

/// What Grok's window title says while it asks, as recorded: over a command, over one in a terminal without focus, where
/// the warning blinks, over a plan and over a question of its own.
private let groksAskingTitles = [
    ["⚠ Action required - ⠧ - Write down every finding… - Look at the upload queue - grok"],
    [
        "⚠ Action required - ⠧ - Write down every finding… - Look at the upload queue - grok",
        "⠧ - Write down every finding… - Look at the upload queue - grok"
    ],
    ["⠧ - Running Plan: Exit - Look at the upload queue - grok"],
    ["⠧ - Waiting for answers: What should happen to a file that keeps … - Look at the upload queue - grok"]
]

/// Grok, read off its screen because it never heard that Kelp takes its reports. It draws its clock 25 times a second,
/// which pushes a question out of the last lines before it counts as quiet, and sets a title with it.
private struct ScreenGrok {
    static let question = "Auto-review couldn't review this action.\u{1B}[25;3H┃  2 \u{1B}[1m(●) Yes, proceed"
    let start = Date(), manifest: AgentManifest
    var detector: StatusDetector, screen = ScreenGrok.question

    /// It asked 8 s ago. Its blinking title is off now, and was as its state was settled.
    init(asking titles: [String]) throws {
        manifest = try #require(AgentManifest.presets.first { $0.id == "grok" })
        detector = StatusDetector(manifest: manifest)
        detector.input(at: start)
        detector.output(Self.question, at: start)
        draw(titles, 1...200)
    }
    /// Draws the clock at each of `frames`, every title for half a second.
    mutating func draw(_ titles: [String], _ frames: ClosedRange<Int>) {
        for frame in frames {
            let text =
                "\u{1B}[?2026h\u{1B}[14;5H◆ \u{1B}[14;34H7\u{1B}[14;67H1\u{1B}[0m"
                + "\u{1B}]0;\(titles[frame / 13 % titles.count])\u{07}\u{1B}[?2026l"
            screen += text
            detector.output(text, at: start + Double(frame) / 25)
            detector.tick(at: start + Double(frame) / 25)
        }
    }
}

@Test(arguments: groksAskingTitles) func groksTitleSaysThatItAsks(titles: [String]) throws {
    var grok = try ScreenGrok(asking: titles)
    #expect(grok.detector.status == .waiting && grok.detector.source.hasSuffix("its title says it asks"))
    // The user comes to it: its terminal gets the focus, and all is drawn again.
    grok.detector.output(ScreenGrok.question, at: grok.start + 8.02)
    #expect(grok.detector.status == .waiting)
    // Read again by the next kelpd, after an update.
    var next = StatusDetector(manifest: grok.manifest)
    next.adopted(.waiting, screen: grok.screen, hooked: false)
    #expect(next.status == .waiting)
}

/// Its question is over when its title says no more of it, whatever ended it: a key Kelp doesn't know for an answer, too.
@Test(arguments: groksAskingTitles) func groksQuestionEndsWithItsTitle(titles: [String]) throws {
    var works = try ScreenGrok(asking: titles)
    works.draw(["⠧ - Responding - Look at the upload queue - grok"], 201...400)
    #expect(works.detector.status == .working)

    var stops = try ScreenGrok(asking: titles)
    stops.draw(["Look at the upload queue - grok"], 201...201)
    #expect(stops.detector.tick(at: stops.start + 10.1) == .working)
    #expect(stops.detector.tick(at: stops.start + 13.2) == .done)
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
