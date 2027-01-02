import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit

// A task's draft on Agents Overview's page: where it is listed, and the pictures it is compared by.

/// A goal of one task, "Share a station", whose chat drew `drafts` of it and rests since.
@MainActor func withADraft(_ drafts: [TreeDraft], talk: [TreeTalk] = []) throws -> (app: AppModel, model: OverviewModel)
{
    let (app, model) = madeUpGoals()
    var share = madeTask("share", "Share a station", state: .drafted, chat: "jump")
    share.lands = .draft
    share.talk = talk
    share.drafts = drafts.enumerated().map { at, draft in
        var draft = draft
        draft.number = at + 1
        return draft
    }
    app.land(TreesEvent(trees: [madeTree("share", "Share a station", repo: "site", .running, [share])]))
    app.sessions.removeAll { ["ask", "merge"].contains($0.id) }
    return (app, model)
}
/// A picture of a phone's screen in one colour, with a bar where Share would be.
@MainActor func madePicture(_ name: String, bar: CGFloat) throws -> String {
    let size = NSSize(width: 180, height: 300), image = NSImage(size: size)
    image.lockFocus()
    NSColor(calibratedRed: 0.09, green: 0.18, blue: 0.26, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 20, yRadius: 20).fill()
    NSColor(calibratedRed: 0.36, green: 0.72, blue: 0.9, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 24, y: bar, width: 132, height: 26), xRadius: 8, yRadius: 8).fill()
    image.unlockFocus()
    let png = image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(
        using: .png, properties: [:])
    let file = tmp().appendingPathComponent(name + ".png")
    try #require(png).write(to: file)
    return file.path
}
private func draft(_ words: String = "Where should it be?") -> TreeDraft {
    TreeDraft(words: words, options: [.init(name: "At the top"), .init(name: "Under the card")])
}

/// A draft stands under Needs You with its number from the second on, and its chat is neither finished nor at work. In
/// the sidebar the chat's name is orange, until the manager is at what the user said.
@MainActor @Test func aDraftNeedsTheUser() throws {
    let (app, model) = try withADraft([draft()])
    func desk() -> OverviewDesk { OverviewDesk(model.cards, app: app, since: model.today) }
    let need = try #require(desk().needs.first)
    #expect(desk().needs.map(\.id) == ["share/share"])
    #expect(NeedCard.asks(need, app) == "Where should it be?" && NeedCard.name(need) == "Share a station")
    #expect(!desk().finished.map(\.id).contains("jump") && !desk().singles.map(\.id).contains("jump"))
    let chat = try #require(app.session("jump")), other = try #require(app.session("alerts"))
    #expect(app.waitsWithDraft(chat) && !app.waitsWithDraft(other))

    changeGoal(app, "share") { tree in
        tree.tasks[0].drafts?.append(draft("It is beside the name now"))
        tree.tasks[0].drafts?[1].number = 2
    }
    #expect(NeedCard.asks(try #require(desk().needs.first), app) == "It is beside the name now")
    changeGoal(app, "share") { $0.tasks[0].talk = [.init(who: .user, words: "Larger", draft: 2)] }
    #expect(desk().needs.isEmpty && !app.waitsWithDraft(chat))
    // Until the manager passed it on it is with them, and not gone from the page.
    let passing = try #require(desk().works.first { $0.task != nil })
    #expect(passing.id == "share/share" && passing.does([]) == "With the manager")
}

/// What is only to look at: the draft's own pictures, after one of the draft before it, by which it can be compared.
@MainActor @Test func aNewDraftStandsBesideTheOneBefore() {
    var first = draft(), second = TreeDraft(words: "Moved it", options: [])
    first.options[0].picture = "/1.png"
    (first.number, second.number) = (1, 2)
    second.views = [.init(name: "", picture: "/2.png"), .init(name: "With a long name", picture: "/3.png")]
    #expect(DraftAsks.views(first, after: nil).isEmpty)   // its options are to choose from
    #expect(
        DraftAsks.views(second, after: first) == [
            .init(name: "Draft 1", path: "/1.png", isNew: false), .init(name: "Draft 2", path: "/2.png", isNew: true),
            .init(name: "With a long name", path: "/3.png", isNew: true)
        ])
    second.views = []
    #expect(DraftAsks.views(second, after: draft()).isEmpty)   // neither has a picture
}

/// The pill beside a task names the way it lands, and a task from before there were drafts comes as a pull request.
@Test(
    arguments: [
        (nil, "Pull request"), (.pull, "Pull request"), (.draft, "Draft first"), (.main, "Straight to main")
    ]
        as [(TreeTask.Landing?, String)])
func howATaskLandsIsNamed(lands: TreeTask.Landing?, name: String) {
    #expect((lands ?? .pull).name == name)
}

/// With KELP_SHOT set, pictures of a draft in each of its states (`picture`).
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KELP_SHOT"] != nil))
func theDraftsInPictures() async throws {
    let top = try madePicture("top", bar: 236), under = try madePicture("under", bar: 40),
        held = try madePicture("held", bar: 140)
    let first = TreeDraft(
        words: "Share sends a link with the station’s name and its next high water. Where should it be?",
        options: [
            .init(name: "At the top", why: "Always in sight", picture: top),
            .init(name: "Under the card", why: "Largest, but the card grows", picture: under),
            .init(name: "Hold the card", why: "Nothing new on the screen", picture: held)
        ],
        parts: [.init(name: "Also as a picture", isOn: true), .init(name: "Copy the times as text", isOn: false)],
        page: "/tmp/og/share.html")
    let second = TreeDraft(
        words: "Moved it. Long names now end in “…” so the button always fits.", options: [],
        views: [.init(name: "", picture: held), .init(name: "With a long name", picture: under)])
    let talk = [
        TreeTalk(who: .user, words: "Top is right, but it is too far from the name.", draft: 1),
        TreeTalk(who: .manager, words: "Put Share beside the name and keep it large enough for a thumb.", draft: 1)
    ]
    for (name, drafts, said) in [("draft", [first], []), ("draft-2", [first, second], talk)] {
        let (app, model) = try withADraft(drafts, talk: said)
        for (kind, width, height) in [("", 1044, 760), ("-narrow", 620, 1500)] as [(String, CGFloat, CGFloat)] {
            try await picture(
                name + kind, OverviewView(app: app, model: model, place: OverviewPlace(), field: OverviewField()),
                width: width, height: height)
        }
    }
    let (app, _) = madeUpGoals()
    var tree = madeTree(
        "two", "Two things", .draft, [madeTask("share", "Share a station"), madeTask("typo", "Fix the typo")])
    (tree.tasks[0].lands, tree.tasks[1].lands) = (.draft, .main)
    try await picture("block", ChatNewTasks(app: app, tree: tree, isLast: true).padding(), width: 620, height: 260)
}
