import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

// The page of helpers: the switch of the load, and how many agents work on each machine.

@Test(
    arguments: [
        (AgentPlaces(most: 3, working: 2), "2 of 3 at work"),
        (AgentPlaces(most: 3, isBusy: true, working: 2), "2 of 3 at work"),
        (
            AgentPlaces(most: 3, isBusy: true, working: 2, waiting: 1),
            "2 of 3 at work. The next one waits, the Mac is busy"
        ),
        (AgentPlaces(most: 3, working: 3, waiting: 2), "3 of 3 at work. The next one waits for a place"),
        (AgentPlaces(most: 3, working: 1, waiting: 1), "1 of 3 at work"),   // it starts at the next look
        (AgentPlaces(most: nil, working: 7), "7 at work"),
        (AgentPlaces(host: "harbour", most: 3, working: 1), "1 of 3 at work, over SSH")
    ] as [(AgentPlaces, String)])
@MainActor func aMachineSaysWhoWorksThere(_ place: AgentPlaces, says: String) { #expect(PlaceRow.words(place) == says) }

/// The same menu lists the projects, each with what the manager knows about it.
@MainActor @Test func theManagersMenuListsWhatItKnows() throws {
    let (app, _) = madeUpGoals(), place = OverviewPlace()
    func about() -> NSMenu? {
        OverviewMenu.make(app, show: place.show).items.first { $0.title == "What It Knows About" }?.submenu
    }
    let projects = try #require(about()).items
    #expect(projects.map(\.title) == app.repos.map(\.name))
    try #require(projects.last?.representedObject as? ClosureTarget).fire()
    #expect(place.page == .project(app.repos[2].id))
    app.settings.apply([SettingKeys.overviewTalk.key: .string("off")])
    #expect(about() == nil)   // nobody is there who knows
}

/// The menu of the manager's logo opens the page, which names every machine.
@MainActor @Test func theHelpersOpenFromTheManagersMenu() throws {
    let (app, model) = madeUpGoals(), place = OverviewPlace()
    let menu = OverviewMenu.make(app, show: place.show)
    try #require(menu.items.first { $0.title == "Helpers" }?.representedObject as? ClosureTarget).fire()
    #expect(place.page == .helpers)
    let stage = Stage(
        app: app, model: model, place: place, answers: OverviewAnswers(),
        desk: OverviewDesk([], app: app, since: model.today), costs: nil, wide: true)
    app.land(
        AgentPlacesEvent(places: [
            AgentPlaces(most: 3, isBusy: true, working: 2, waiting: 1),
            AgentPlaces(host: "harbour", most: 3, working: 1)
        ]))
    let page = NSHostingView(rootView: OverviewHelpers(stage: stage).frame(width: 700, height: 500))
    page.layoutSubtreeIfNeeded()
    let words = spoken(in: page).compactMap(\.spokenWords).joined(separator: "\n")
    for part in ["Helpers", "Load", "Where agents run", "This Mac", "The next one waits", "harbour", "over SSH"] {
        #expect(words.contains(part), "\(part)")
    }
}
