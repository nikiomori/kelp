import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private func waiting(_ summary: String, _ id: String = "s") -> Session {
    var made = Session(id: id, worktreeId: "w", cwd: "/r", command: "omp", agent: "omp", status: .waiting)
    made.summary = summary
    return made
}

/// A plan is asked in words of its own wherever a permission is, and one card never starts two plans.
@MainActor @Test func aPlanHasWordsOfItsOwn() {
    #expect(StripCardKind.of(waiting(PlanAsk.question)) == .permission)
    #expect(StripModel.permission(PlanAsk.question).title == "Start with this plan?")
    #expect(StripModel.allow(PlanAsk.question) == "Start" && StripModel.deny(PlanAsk.question) == "Keep Planning")
    #expect(StripModel.allow("Allow ls?") == "Allow" && StripModel.deny("Allow ls?") == "Deny")
    for (summary, places) in [(PlanAsk.question, 2), ("Allow ls?", 1)] {
        let asking = [waiting(summary, "a"), waiting(summary, "b")]
        #expect(SameQuestion.places(asking, project: { _ in "p" }).count == places)
    }
}

/// The chat answers a command of several lines; elsewhere, where only its first line shows, the terminal does.
@MainActor @Test func theChatAsksForACommandOfSeveralLines() {
    let app = AppModel(builtins: [])
    var session = waiting("Allow cd app …?")
    app.sessions = [session]
    let model = ChatModel(id: "s", app: app)
    #expect(model.asks == .look && StripCardKind.of(session) == .look)
    session.asksWhole = "cd app\nswift test"
    app.sessions = [session]
    #expect(model.asks == .permission && StripCardKind.of(session) == .look)
}

/// A question with its answers known is asked with them, a permission's too, in the chat and on the strip. The strip
/// lets a command run only when all of it fits its card.
@MainActor @Test func aCommandWithItsOwnAnswersIsAskedWithThem() {
    let app = AppModel(builtins: [])
    var session = waiting("Allow Edit to a.swift?")
    (session.choices, session.asksWhole) = (["Yes", "No, reject"], "touch a && ls")
    app.sessions = [session]
    #expect(ChatModel(id: "s", app: app).asks == .choices(["Yes", "No, reject"]))
    #expect(StripCardKind.of(session) == .choices(["Yes", "No, reject"]))
    #expect(StripCard.whole("touch a && ls") == "touch a && ls")
    #expect(StripCard.whole(String(repeating: "touch a && ", count: 40)) == nil)
}
