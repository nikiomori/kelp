import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// With KELP_SHOT set, pictures of the page in each of its states (`picture`).
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KELP_SHOT"] != nil))
func thePageInPictures() async throws {
    let (app, model) = madeUpGoals()
    app.land(
        RoutinesEvent(
            routines: [
                Routine(
                    id: "l", name: "Look at last night’s test run", repoId: "tide", agent: "grok", prompt: "x",
                    every: .daily, enabled: true, chore: .overview, allProjects: true)
            ], runs: []))
    let place = OverviewPlace()
    func shoot(_ name: String, typed: String = "", width: CGFloat = 1044, height: CGFloat = 760) async throws {
        let field = OverviewField()   // one for each picture: the page before takes its own along when it goes
        field.text = typed
        let page = OverviewView(app: app, model: model, place: place, field: field)
        try await picture(name, page, width: width, height: height)
    }
    func show(_ id: String) throws {
        let needs = OverviewNeed.all(app)
        place.show(try #require(needs.first { $0.id == id }), app)
    }
    try await shoot("plan")
    try await shoot("plan-narrow", width: 700, height: 1500)
    place.drafts["harbour"] = .init(out: ["heights"], picked: [1: app.trees[0].questions[0].choices[1]])
    try await shoot("plan-typed", typed: "What is the wind doing in tide?")
    for id in ["ask", "merge", "night"] {
        try show(id)
        try await shoot(id)
    }
    place.show(.goal("stations"))
    try await shoot("goal-long")
    changeGoal(app, "harbour") { tree in
        (tree.state, tree.questions[0].answer) = (.running, "Made up")
        for i in tree.tasks.indices { tree.tasks[i].allowed = true }
        (tree.tasks[0].state, tree.tasks[0].number) = (.merged, 141)
        (tree.tasks[1].state, tree.tasks[1].chat) = (.working, "empty")
        (tree.tasks[2].state, tree.tasks[2].number) = (.ready, 143)
        (tree.tasks[3].state, tree.tasks[3].chat) = (.working, "names")
    }
    place.show(.goal("harbour"))
    try await shoot("goal")
    changeGoal(app, "harbour") { tree in
        for i in tree.tasks.indices { (tree.tasks[i].state, tree.tasks[i].number) = (.merged, 141 + i) }
        (tree.state, tree.changed) = (.done, Date())
        tree.told = "It opens on your own station, without a network too, and shows tomorrow."
    }
    try await shoot("finished")
    changeGoal(app, "harbour") { tree in
        (tree.state, tree.tasks, tree.title, tree.asked) = (.draft, [], nil, Date())
    }
    try await shoot("planning")
    app.sessions.removeAll { ["ask", "merge"].contains($0.id) }
    app.land(TreesEvent(trees: [app.trees[1]]))
    place.show(.helpers)
    for (name, now) in [
        ("helpers", AgentPlaces(most: 4, working: 2)),
        ("helpers-busy", .init(most: 4, isBusy: true, working: 1, waiting: 2)),
        ("helpers-off", .init(most: nil, working: 6))
    ] {
        app.settings.apply([SettingKeys.overviewLoad.key: .bool(now.most != nil)])
        app.land(AgentPlacesEvent(places: [now]))
        try await shoot(name)
    }
    place.show(.manager)
    try await shoot("quiet")
    app.land(TreesEvent(trees: []))
    let (chats, history) = (app.sessions, model.history)
    (app.sessions, model.history) = (chats.filter { $0.role == .overview }, [:])
    try await shoot("empty")
    (app.sessions, model.history) = (chats, history)
    app.settings.apply([SettingKeys.overviewTalk.key: .string("off")])
    (app.sessions, model.history) = ([], [:])
    app.land(TreesEvent(trees: []))
    app.land(RoutinesEvent(routines: [], runs: []))
    model.facts = [
        OverviewFact(repoId: "harbour-api", kind: .fails, workflows: ["Tests"]),
        OverviewFact(
            repoId: "tide", kind: .ready,
            pulls: [
                .init(number: 141, title: "High water on the card", head: "a"),
                .init(number: 143, title: "Dark icon", head: "b")
            ])
    ]
    try await shoot("first")
}
