import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The rows of the agents that a chat's agent started.

private let start = Date(timeIntervalSince1970: 1_000_000)

@MainActor private func chat(
    _ agent: String, _ helpers: [ChatHelper], status: AgentStatus = .working,
    notRun: SessionConversation.Step.NotRun? = nil
) -> (ChatModel, AppModel) {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: agent, agent: agent, status: status)]
    var step = SessionConversation.Step(tool: "Agent", detail: "", id: "t")
    (step.helpers, step.notRun) = (helpers, notRun)
    var run = ChatModel.Turn(id: "d", role: .did, text: "Started 1 agent", at: start)
    run.steps = [step]
    model.show(
        .init(turns: [.init(id: "u", role: .user, text: "Go", at: start - 5), run], more: false, known: true))
    return (model, app)
}
private func helper(_ id: String, ended: Bool = false, failed: Bool = false, at: Date = start) -> ChatHelper {
    var helper = ChatHelper(id: id, task: "Review it", started: at)
    helper.ended = ended ? at + 60 : nil
    helper.failed = failed ? true : nil
    return helper
}

@Test @MainActor func aClaudeAgentWorksWhileItsHookSaysSo() {
    let (model, app) = chat("claude", [helper("a1")])
    #expect(model.state(of: helper("a1")) == .left() && model.toldRuns.isEmpty)
    let run = Subagent(id: "a1", kind: "reviewer", task: "Review it", started: start)
    app.sessions[0].subagentRuns = [run]
    #expect(model.state(of: helper("a1")) == .working(run: run) && model.toldRuns == ["a1"])
    #expect(model.state(of: helper("toolu_1")) == .working(run: run))   // its id isn't told yet: its task is
    #expect(model.state(of: helper("a2", ended: true)) == .done)
    #expect(model.state(of: helper("a2", ended: true, failed: true)) == .failed)
    #expect(model.state(of: helper("a1", ended: true)).works)   // sent on with more to do
}

/// One that nothing is known of is only counted, until it asks for something, and one with a row where it was started
/// isn't named twice.
@Test @MainActor func theAgentsAtWorkAreNamedOnce() {
    let (model, app) = chat("muse", [helper("a1")])
    var runs = [("a1", "", "Review it"), ("b", "", nil), ("c", "explorer", nil), ("d", "", "Count it"), ("e", "", nil)]
        .map { Subagent(id: $0.0, kind: $0.1, task: $0.2, started: start) }
    runs[4].asks = true
    app.sessions[0].subagentRuns = runs
    #expect(model.untoldRuns.map(\.id) == ["e", "c", "d"])   // who asks comes first
}

/// One that was given more to do has a row for each time, and one is at work.
@Test @MainActor func anAgentGivenMoreToDoWorksInItsLastRow() {
    let first = helper("a1", ended: true), more = helper("a1", at: start + 90)
    let (model, app) = chat("codex", [first, more])
    let run = Subagent(id: "a1", kind: "", task: "Review it", started: more.started)
    app.sessions[0].subagentRuns = [run]
    #expect(model.state(of: first) == .done && model.state(of: more) == .working(run: run))
}

@Test @MainActor func anOhMyPiAgentWorksInItsTurnOrWhileItsFileGrows() {
    let (model, app) = chat("omp", [helper("Finder")])
    #expect(model.state(of: helper("Finder")) == .working(run: nil))
    #expect(model.state(of: helper("Old", at: start - 60)) == .left())   // from a turn before
    #expect(model.state(of: helper("Finder", ended: true)) == .done)
    app.sessions[0].status = .done
    #expect(model.state(of: helper("Finder")) == .left())
    let step = SubagentStep(tool: "Read", detail: "a.swift", at: start)
    app.land(SubagentsEvent(session: "a", steps: ["Finder": .init(step: step, touched: Date())]))
    #expect(model.state(of: helper("Finder")).works)
    app.sessions[0].status = .exited
    #expect(model.state(of: helper("Finder")) == .left())
}

/// Grok asks before it starts one, and the turn goes on for as long.
@Test @MainActor func anAgentThatIsAskedAboutHasNotEnded() {
    let (model, app) = chat("grok", [helper("call 0")], status: .waiting)
    app.sessions[0].summary = #"Start subagent "Review it"?"#
    app.sessions[0].choices = ["Yes, start this subagent", "No, reject"]
    #expect(model.state(of: helper("call 0")).works)
    (app.sessions[0].status, app.sessions[0].choices) = (.idle, nil)
    #expect(model.state(of: helper("call 0")) == .left())
}

/// An agent whose start the user said no to didn't fail: its row says what became of it, and has no red in it.
@Test(
    arguments: [(nil, .failed, "Failed"), (.denied, .left(.denied), "Denied"), (.skipped, .left(.skipped), "Skipped")]
        as [(SessionConversation.Step.NotRun?, ChatHelperState, String)])
@MainActor func anAgentThatNeverBeganDidntFail(
    why: SessionConversation.Step.NotRun?, state: ChatHelperState, words: String
) {
    let one = helper("a", ended: true, failed: true), (model, _) = chat("grok", [one], notRun: why)
    #expect(model.state(of: one) == state && state.words == words)
}

/// A click on an agent at work opens what it did, where its program keeps that.
@Test(arguments: [
    ("claude", true), ("opencode", true), ("kilo", true), ("codex", true), ("grok", true), ("qwen", true),
    ("crush", true), ("hermes", false)
])
@MainActor func aRowOpensWhatItsAgentDid(program: String, opens: Bool) {
    let (_, app) = chat(program, [])
    let run = Subagent(id: "a1", kind: "reviewer", task: "Review it", started: start)
    #expect((SubagentWork(run, of: "a", in: app).open != nil) == opens)
}

@Test(arguments: [(3, 2, "3 agents, 2 at work"), (3, 0, "3 agents")])
@MainActor func theLineCountsTheAgents(all: Int, work: Int, words: String) {
    #expect(ChatAgents.words(all, work: work) == words)
}

/// Under the line of a finished turn its agents keep their rows.
@Test func aFoldKnowsItsAgents() {
    var step = SessionConversation.Step(tool: "Agent", detail: "", id: "t")
    step.helpers = [helper("a"), helper("b")]
    var run = SessionConversation.Turn(id: "d", role: .did, text: "", at: start)
    run.steps = [.init(tool: "Read", detail: "a"), step]
    #expect(ChatFold(work: [run], began: nil, ended: nil, before: "x").helpers.map(\.id) == ["a", "b"])
}
