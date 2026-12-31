import Core
import Foundation
import SwiftUI
import Testing

@testable import BuiltinAgents
@testable import KelpKit

// Kelp's own question in Agents Overview: whether it may connect to a server.

/// It reads in the user's language, and the answer that goes back is the one kelpd knows. The manager's own questions
/// stay as it wrote them.
@MainActor @Test func theQuestionAboutAServerIsKelps() throws {
    var tree = madeTree("names", "Rename stations", repo: "harbour-api", .running, [madeTask("two", "Rename stations")])
    tree.tasks[0].allowed = true
    try tree.askToConnect("harbour-server", for: ["two"])
    let question = try #require(tree.openQuestions.first)
    #expect(question.shown == String(localized: "Connect to \("harbour-server")?"))
    #expect(question.choices.map(question.shown(_:)) == [String(localized: "Connect"), String(localized: "Not Now")])
    let theirs = TreeQuestion(id: 2, text: "Which plan?", choices: ["Connect"], holds: [])
    #expect(theirs.shown == "Which plan?" && theirs.shown("Connect") == "Connect")

    let (app, model) = madeUpGoals()
    app.land(TreesEvent(trees: [tree]))
    let need = try #require(OverviewDesk(model.cards, app: app, since: model.today).needs.first { $0.id == "names" })
    #expect(NeedRow.verb(need) == String(localized: "Asks you"))
    var draft = OverviewPlace.Draft()
    draft.picked = [question.id: TaskTree.connect]
    #expect(GoalAsks.answers(tree, draft) == [question.id: TaskTree.connect])
}

/// With KELP_SHOT set, a picture of the question (`picture`).
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KELP_SHOT"] != nil))
func theServersQuestionInPictures() async throws {
    let (app, model) = madeUpGoals(), place = OverviewPlace()
    changeGoal(app, "stations") { tree in
        for at in tree.tasks.indices where tree.tasks[at].state != .merged {
            (tree.tasks[at].state, tree.tasks[at].chat, tree.tasks[at].allowed) = (.planned, nil, true)
        }
        var question = TreeQuestion(
            id: 1, text: "Connect?", choices: [TaskTree.connect, TaskTree.notNow], holds: ["two"])
        question.connects = "harbour-server"
        tree.questions = [question]
    }
    place.show(try #require(OverviewNeed.all(app).first { $0.id == "stations" }))
    for (name, width) in [("server", 1044.0), ("server-narrow", 700)] {
        let page = OverviewView(app: app, model: model, place: place, field: OverviewField())
        try await picture(name, page, width: width, height: 760)
    }
}
