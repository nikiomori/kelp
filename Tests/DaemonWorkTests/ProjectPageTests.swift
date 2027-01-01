import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What the manager knows about a project: who writes it, and who is told what the user said.

@Test func theManagersPageAboutAProject() async throws {
    let r = try await world()
    defer { r.d.stop() }
    let id = r.repo.id, new = try await r.c.call(ProjectPage(repoId: id))
    #expect(new.changed == nil && ProjectNotes(new.text).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: new.path))   // looking writes nothing
    let words = "Never change the\ncolours of the dial"
    #expect(try await r.c.call(ProjectKnow(repoId: id, told: words)).changed != nil)
    _ = try await r.c.call(
        ProjectKnow(repoId: id, what: "The tide page.", places: ["Card: the card", "Dial: the chart"]))
    _ = try await r.c.call(ProjectKnow(repoId: id, places: ["Card: the card"], lands: ["Tests take 4 minutes"]))
    let page = try await r.c.call(ProjectKnow(repoId: id, told: "Ask before you add a font"))
    #expect(
        page.text == """
            # \(r.repo.name)

            ## What it is
            The tide page.

            ## Where things are
            - `Card` the card

            ## How work lands here
            - Tests take 4 minutes

            ## From you
            - Never change the colours of the dial
            - Ask before you add a font

            """)
    #expect(try await r.c.call(ProjectPage(repoId: id)) == page)
    // Opened to be changed by hand: the file is as it was.
    #expect(try await r.c.call(ProjectKnow(repoId: id)).text == page.text)
    #expect(try String(contentsOfFile: page.path, encoding: .utf8) == page.text)
}

/// The page is read before every piece of work, so it stays short, and it is only about a project in Kelp.
@Test func aPageStaysShortAndIsAboutAProject() async throws {
    let r = try await world(), id = r.repo.id
    defer { r.d.stop() }
    for bad in [
        ProjectKnow(repoId: id, places: Array(repeating: "Card: the card", count: 13)),
        ProjectKnow(repoId: id, what: String(repeating: "x", count: 241)), ProjectKnow(repoId: "../notes", what: "x")
    ] { await #expect(throws: RPCError.self) { try await r.c.call(bad) } }
    await #expect(throws: RPCError.self) { try await r.c.call(ProjectPage(repoId: "../notes")) }
    #expect(try await r.c.call(ProjectPage(repoId: id)).changed == nil)
}

/// Whoever works on a task, and whoever judges it, is told what the user said about its project, and none of the rest.
@Test func whatTheUserSaidGoesToEveryTask() async throws {
    let r = try await world()
    defer { r.d.stop() }
    let page = try await r.c.call(
        ProjectKnow(repoId: r.repo.id, what: "The tide page.", told: "Never change the colours of the dial"))
    let told = ProjectPages(root: r.d.sessions.root).told(r.repo)
    #expect(ProjectNotes(page.text)[.told] == told)
    var tree = TaskTree(repoId: r.repo.id, words: "A dial")
    try tree.add(.init(id: "dial", title: "Dial", words: "Build it.", done: "It shows."))
    let prompt = tree.prompt(for: tree.tasks[0], told: told)
    #expect(prompt.contains("What the user wants of all work here:\n- Never change the colours of the dial\n"))
    #expect(!prompt.contains("The tide page."))
    #expect(!tree.prompt(for: tree.tasks[0]).contains("all work here"))
}
