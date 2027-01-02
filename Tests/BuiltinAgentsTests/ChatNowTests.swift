import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The line over the field: what the agent is after, how far it is, and who works for it.

private let start = Date(timeIntervalSince1970: 1_000_000)

@MainActor private func chat(_ change: (inout Session) -> Void = { _ in }) -> (ChatModel, AppModel) {
    let app = BareApp().app
    var session = Session(id: "a", worktreeId: "w", cwd: "/p", command: "omp", agent: "omp", status: .working)
    change(&session)
    app.sessions = [session]
    return (ChatModel(id: "a", app: app), app)
}

/// So does its goal, and one that has only one of them leaves the other to the hooks.
@Test @MainActor func theFilesPlanComesBeforeTheHooks() {
    let (model, app) = chat {
        $0.plan = SessionPlan([.init("Run", .now)])
        $0.goal = "Tests pass"
    }
    #expect(model.aims == ChatAims(plan: [.init(items: [.init("Run", .now)])], goal: .init("Tests pass")))
    let told = ChatAims(plan: [.init(name: "Fix", items: [.init("Write", .todo)])])
    var read = SessionConversation.Conversation(turns: [], more: false, known: true)
    read.aims = told
    model.show(read)
    #expect(model.aims == ChatAims(plan: told.plan, goal: .init("Tests pass")))
    read.aims = ChatAims(goal: .init("Docs read well"))
    model.show(read)
    #expect(model.aims == ChatAims(plan: [.init(items: [.init("Run", .now)])], goal: .init("Docs read well")))
    app.sessions[0].status = .exited
    #expect(model.aims == nil)
}

@Test @MainActor func aFinishedPlanLeaves() {
    let (model, _) = chat { $0.plan = SessionPlan([.init("Run", .done)]) }
    #expect(model.aims == nil)
}

@Test @MainActor func theTeamIsWhoStartedWithAnAgentAtWork() {
    let (model, _) = chat()
    func run(_ id: String, _ helpers: [(String, Bool)]) -> ChatModel.Turn {
        var step = SessionConversation.Step(tool: "Task", detail: "", id: id)
        step.helpers = helpers.map { name, over in
            var helper = ChatHelper(id: name, task: name, started: start)
            helper.ended = over ? start + 5 : nil
            return helper
        }
        var turn = ChatModel.Turn(id: id, role: .did, text: "", at: start)
        turn.steps = [step]
        return turn
    }
    let turns = [run("x", [("Old", true)]), run("y", [("Finder", false), ("Reviewer", true)])]
    model.show(.init(turns: turns, more: false, known: true))
    #expect(model.team.map(\.helper.id) == ["Finder", "Reviewer"] && model.team.map(\.turn) == ["y", "y"])
}

/// A click on an agent whose turn is folded goes to the line of that work.
@Test func aFoldHoldsItsTurns() {
    let run = SessionConversation.Turn(id: "d", role: .did, text: "", at: start)
    let fold = ChatItem.fold(ChatFold(work: [run], began: nil, ended: nil, before: "x"))
    #expect(fold.holds("d") && !fold.holds("x"))
    #expect(ChatItem.turn(run).holds("d") && !ChatItem.turn(run).holds("e"))
}

/// The time after a goal goes on by the second in its first minute, which says seconds.
@Test @MainActor func aGoalsClockGoesOnFromItsStart() {
    func width(after seconds: Double) -> CGFloat {
        let goal = ChatAims.Goal("Tests pass", since: Date() - seconds)
        return NSHostingView(rootView: ChatGoalTime(goal: goal, runs: true)).fittingSize.width
    }
    #expect(width(after: 40.5) > width(after: 0.5))
}
