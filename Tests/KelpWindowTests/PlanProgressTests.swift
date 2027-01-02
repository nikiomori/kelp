import AppKit
import Core
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private let plan = SessionPlan([.init("Read the test", .done), .init("Running tests", .now), .init("Ship it", .todo)])

private func chat(
    _ status: AgentStatus = .working, plan: SessionPlan? = plan, step: SessionStep? = nil, asks: String = ""
) -> Session {
    var s = Session(cwd: "/", command: "claude", agent: "claude", status: status)
    s.summary = asks
    s.plan = plan
    s.step = step
    return s
}

/// Where rows say what an agent does, a working agent with a plan says how far it is and the step it is on, in the
/// plan's words, before its tool's step. A chat that asks says what it asks; with no plan, the tool's step shows.
@MainActor
@Test(
    arguments: [
        (chat(step: .init(.running, "npm test")), "1/3 · Running tests"),
        (chat(plan: SessionPlan([.init("Read", .done), .init("Ship", .todo)])), "1/2"),   // between steps
        (chat(plan: nil, step: .init(.running, "npm test")), "Running npm test"),
        (chat(.waiting, asks: "Allow npm test?"), "Allow npm test?")
    ] as [(Session, String)])
func aWorkingRowSaysHowFarThePlanIs(s: Session, says: String) {
    #expect(s.askLine(mode: "always")?.text == says)
}

/// The working mark fills as the plan gets done; a program's own report wins, and nothing fills once the agent stops.
@Test @MainActor func theWorkingMarkFillsAsThePlanGetsDone() {
    let mark = StatusMark()
    mark.status = .working
    mark.follow(chat())
    #expect(mark.progress == 1.0 / 3)
    var reported = chat()
    reported.progress = 50
    mark.follow(reported)
    #expect(mark.progress == 0.5)
    mark.follow(chat(.done))
    #expect(mark.progress == nil)
    mark.follow(chat(plan: nil))
    #expect(mark.progress == nil)
}

/// The card shows seven steps at most: the step now with the two before it and the ones after, and how many it leaves
/// out.
@MainActor
@Test(
    arguments: [
        (3, 1, 0..<3, 0),
        (12, 0, 0..<7, 5),
        (12, 6, 4..<11, 5),
        (12, 11, 5..<12, 5),
        (10, 10, 3..<10, 3)   // every step done: the last ones
    ] as [(Int, Int, Range<Int>, Int)])
func theCardShowsSevenStepsAroundTheOneNow(count: Int, now: Int, shown: Range<Int>, more: Int) {
    let steps = SessionPlan(
        (0..<count).map { .init("Step \($0)", $0 < now ? .done : $0 == now ? .now : .todo) })
    let (items, left) = PlanList.shown(steps)
    #expect(items == Array(steps.items[shown]) && left == more)
}
