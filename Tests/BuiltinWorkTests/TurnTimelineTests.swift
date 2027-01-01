import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinWork

private let start = Date(timeIntervalSince1970: 1_000_000)

private func step(
    _ agent: Int, _ kind: AgentWork.Step.Kind, _ from: TimeInterval, _ to: TimeInterval?, detail: String = "x",
    tool: String = "Bash", other: Int? = nil
) -> AgentWork.Step {
    var step = AgentWork.Step(
        agent: agent, kind: kind, tool: tool, detail: detail, at: start.addingTimeInterval(from))
    step.until = to.map { start.addingTimeInterval($0) }
    step.other = other
    return step
}

/// A turn of three agents: the session's own reads, starts two Explore subagents, runs a build, fails a test, runs it
/// again for the longest, and asks.
private func turn() -> AgentWork {
    var work = AgentWork()
    work.turns = [.init(prompt: "go", at: start)]
    work.turn = 0
    work.agents = [
        .init(role: .main, agent: "claude", name: "Claude"), .init(role: .subagent, agent: "claude", name: "Explore"),
        .init(role: .subagent, agent: "claude", name: "Explore")
    ]
    work.steps = [
        step(0, .read, 2, 10, tool: "Read"), step(0, .read, 10, 38, tool: "Read"),
        step(0, .spawn, 45, nil, other: 1), step(0, .spawn, 50, nil, other: 2),
        step(1, .search, 46, 80, tool: "Grep"), step(2, .read, 51, 110, tool: "Read"),
        step(0, .command, 70, 150, detail: "swift build"),
        step(1, .report, 130, nil, other: 0), step(2, .report, 110, nil, other: 0),
        step(0, .failed, 180, 250, detail: "swift test"), step(0, .command, 270, 522, detail: "swift test"),
        step(0, .ask, 528, 580, tool: "AskUserQuestion")
    ]
    return work
}

/// Lanes in the order the agents came, a repeated name numbered; reads in a row folded; the agent's writing between
/// steps; links where a subagent started and reported; how long the turn ran and its longest step.
@Test func aTurnLaysOutInTime() {
    let line = TurnTimeline.make(turn(), names: ["Claude", "Explore", "Explore"], now: start, working: false)
    #expect(line.lanes == ["Claude", "Explore · 1", "Explore · 2"])
    let main = line.bars.filter { $0.lane == 0 && $0.look != .writes }
    #expect(main.map(\.label) == ["Read ×2", "swift build", "swift test", "swift test", "asks you"])
    #expect(main.map(\.look) == [.step, .step, .failed, .step, .asks])
    #expect(main[0].from == 2 && main[0].to == 38)
    let writes = line.bars.filter { $0.lane == 0 && $0.look == .writes }.map { [$0.from, $0.to] }
    #expect(writes == [[0, 2], [38, 70], [150, 180], [250, 270], [522, 528]])
    // A subagent's lane starts where it was started, so its writing begins there.
    #expect(line.bars.filter { $0.lane == 1 }.map(\.look) == [.writes, .step])
    #expect(
        line.links.map { [$0.at, Double($0.from), Double($0.to)] } == [[45, 0, 1], [50, 0, 2], [130, 1, 0], [110, 2, 0]]
    )
    #expect(line.length == 580 && line.steps == 8)
    #expect(line.longest?.bar.label == "swift test" && line.longest?.bar.length == 252)
    #expect(line.summary.longest == "swift test 4m 12s, 43% of the turn")
}

/// A step with no result yet runs until the agent's next one, or until now while the agent works.
@Test(arguments: [(true, 400.0), (false, 300.0)])
func aStepStillRunningEndsAtNow(working: Bool, end: TimeInterval) {
    var work = turn()
    work.steps = [step(0, .command, 300, nil, detail: "swift test")]
    let line = TurnTimeline.make(work, names: ["Claude"], now: start.addingTimeInterval(400), working: working)
    #expect(line.bars.last?.to == end)
    #expect(line.length == end)
}

/// The axis takes the roundest step that leaves room between its marks.
@Test(
    arguments: [
        (580.0, 900.0, 72.0, 60.0), (40.0, 900.0, 72.0, 5.0), (7200.0, 600.0, 72.0, 900.0), (0.0, 900.0, 72.0, 0.0)
    ])
func theAxisPicksARoundStep(length: TimeInterval, width: CGFloat, spacing: CGFloat, step: TimeInterval) {
    let ticks = TurnTimeline.ticks(length: length, width: width, spacing: spacing)
    #expect(ticks.first == 0)
    #expect(ticks.count < 2 || ticks[1] == step)
}

/// The card under a bar says how the step ended and what its request cost.
@Test func aBarsCardSaysHowItEnded() {
    var failed = step(0, .failed, 180, 250, detail: "swift test")
    failed.exit = 1
    failed.tokensIn = 12_400
    failed.tokensOut = 600
    let bar = TurnTimeline.Bar(lane: 0, from: 180, to: 250, look: .failed, label: "swift test", step: failed)
    #expect(StepCard.ended(bar).0 == "Failed after 1m 10s · exit 1")
    #expect(StepCard.facts(bar) == "started 3:00 · 12.4K tokens in, 600 out")
    let asks = TurnTimeline.Bar(lane: 0, from: 528, to: 580, look: .asks, label: "asks you", step: failed)
    #expect(StepCard.ended(asks).0 == "Waited 52s for you")
}
