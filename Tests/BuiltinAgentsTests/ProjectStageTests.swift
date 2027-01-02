import Core
import SwiftUI
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The manager's page about a project, drawn.

/// With KELP_SHOT set, pictures of the page: with every part, in a narrow window, and before anything is known.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KELP_SHOT"] != nil))
func theProjectPageInPictures() async throws {
    let (app, model) = madeUpGoals(), place = OverviewPlace(.project("tide"))
    func shoot(_ name: String, width: CGFloat = 1044, height: CGFloat = 520) async throws {
        try await picture(
            name, OverviewView(app: app, model: model, place: place, field: OverviewField()), width: width,
            height: height)
    }
    place.known["tide"] = .init(
        path: "/tmp/og/tide.md",
        text: """
            # tide

            ## What it is
            The tide page for phones. People at the harbour open it many times a day.

            ## Where things are
            - `Sources/Card` the station card and its buttons
            - `Sources/Dial` the round chart
            - `Tests/Snapshots` pictures of every screen

            ## How work lands here
            - What people see gets a draft first
            - One word or one number goes straight to main
            - Tests take 4 minutes, so merges are tested together

            ## From you
            - Never change the colours of the dial
            """, changed: Date().addingTimeInterval(-12 * 60))
    try await shoot("project")
    try await shoot("project-narrow", width: 640, height: 900)
    place.known["site"] = .init(path: "/tmp/og/site.md", text: "# site\n")
    place.show(.project("site"))
    try await shoot("project-empty")
}

/// A page the user just added to says so, not "in 0 sec.".
@MainActor @Test(arguments: [(0, true), (59, true), (61, false)])
func thePageSaysWhenItChanged(seconds: Double, isJustNow: Bool) {
    let now = Date()
    #expect((ProjectStage.changed(now - seconds, now: now) == "Changed just now") == isJustNow)
}
