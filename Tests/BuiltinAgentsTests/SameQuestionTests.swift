import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private func chat(
    _ id: String, asks summary: String, choices: [String]? = nil, in workspace: String = "w", at: TimeInterval = 0
) -> Session {
    var s = Session(id: id, worktreeId: workspace, cwd: "/", command: "claude", agent: "claude", status: .waiting)
    s.summary = summary
    s.choices = choices
    s.statusAt = Date(timeIntervalSince1970: at)
    return s
}

/// Two chats share a card when they ask the same permission in the same project: the same words, case and runs of
/// spaces aside. Another project, a question with answers to pick, or a chat taken one by one keeps its own card.
@MainActor
@Test(
    arguments: [
        (chat("b", asks: "Allow npm test?"), [:], 1),
        (chat("b", asks: "allow  NPM test?"), [:], 1),
        (chat("b", asks: "Allow npm test?", in: "other"), [:], 2),   // another project
        (chat("b", asks: "Allow npm run build?"), [:], 2),
        (chat("b", asks: "Allow npm test?", in: "none"), [:], 2),   // no project
        (chat("b", asks: "Allow npm test?"), ["b": "Allow npm test?"], 2),   // taken one by one
        (chat("b", asks: "Allow npm test?"), ["b": "Allow git push?"], 1)   // one by one, for an earlier question
    ] as [(Session, [String: String], Int)])
func chatsAskingTheSamePermissionShareACard(b: Session, apart: [String: String], places: Int) {
    let projects = ["w": "kelp", "w2": "kelp", "other": "site"]
    let a = chat("a", asks: "Allow npm test?", in: "w2", at: -1)
    let found = SameQuestion.places([b, a], project: { $0.worktreeId.flatMap { projects[$0] } }, apart: apart)
    #expect(found.count == places)
    #expect(found[0][0].id == "a")   // oldest first
}

/// A question with answers to pick keeps its own card, as its answer can differ by chat.
@MainActor @Test func aQuestionWithAnswersKeepsItsOwnCard() {
    let both = [
        chat("a", asks: "Which layout?", choices: ["Grid", "List"]),
        chat("b", asks: "Which layout?", choices: ["Grid", "List"])
    ]
    #expect(SameQuestion.places(both, project: { _ in "kelp" }).count == 2)
}

/// Closes the card and waits until its panel has faded out, so a test after it doesn't find it on screen.
@MainActor private func goAway(_ here: AnswerHere) async throws {
    here.close()
    try await waitFor { !NSApp.windows.contains { $0 is StripPanel && $0.isVisible } }
}

extension OneAtATime {
    /// One card answers the chats that ask the same: it counts as one question, lists them, and Allow All answers each
    /// chat the question it shows. The first chat that couldn't be answered comes up, and the next question shows.
    @Test func allowAllAnswersEachChatItsOwnQuestion() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let app = rig.app, here = AnswerHere(app), w = rig.workspace.id
        let second = Worktree(repoId: rig.project.id, branch: "docs", path: rig.repo + "-docs")
        app.worktrees.append(second)
        app.sessions = [
            chat("a", asks: "Allow npm test?", in: w, at: 1), chat("b", asks: "allow npm  test?", in: second.id, at: 2),
            chat("c", asks: "Allow git push?", in: w, at: 3)
        ]
        var sent: [String] = []
        defer { StripCard.choose = { app, choose in await app.call(choose) ?? false } }
        StripCard.choose = { _, choose in
            sent.append("\(choose.id) \(choose.answer) \(choose.question ?? "")")
            return choose.id != "b"
        }
        #expect(here.open(app.sessions[1], at: .pane(.zero)))
        let card = try #require(here.card)
        #expect(card.members.map(\.id) == ["a", "b"] && card.counter?.stringValue == "1 of 2")
        let footer = card.footer(.permission).subviews.compactMap { ($0 as? NSButton)?.title }
        #expect(footer.contains("One by One") && footer.contains("Deny All") && footer.contains("Allow All"))
        card.answer("allow")
        #expect(here.card?.session == "c")
        try await waitFor { sent.count == 2 }
        #expect(sent == ["a allow Allow npm test?", "b allow allow npm  test?"])
        try await waitFor { app.workbench.workspaceId == second.id }   // b moved on: it comes up
        try await goAway(here)
    }

    /// The next question of a chat may read like the one its card shows. Its answers arm again, and a click meant for
    /// the one before, on Deny too, isn't an answer to it.
    @Test func theNextQuestionInTheSameWordsArmsTheCardAgain() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let app = rig.app, here = AnswerHere(app)
        var asks = chat("a", asks: "Allow npm test?", in: rig.workspace.id)
        asks.questionId = "1"
        app.sessions = [asks]
        #expect(here.open(asks, at: .pane(.zero)))
        let card = try #require(here.card)
        try await waitFor { card.allow?.isEnabled == true }
        asks.questionId = "2"
        app.upsert(asks)
        try await waitFor { card.members.first?.questionId == "2" }
        #expect(card.allow?.isEnabled == false)
        card.answer("deny")
        #expect(here.card === card)
        try await waitFor { card.allow?.isEnabled == true }
        card.answer("deny")
        #expect(here.card == nil)
        try await goAway(here)
    }

    /// A chat that asks the same while the card is up joins its list, and Allow All arms again, so no chat is allowed
    /// unseen. One answered elsewhere leaves. One by One gives each chat its own card again.
    @Test func aChatThatAsksTheSameJoinsTheCardUpAndArmsItAgain() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let app = rig.app, here = AnswerHere(app), w = rig.workspace.id
        app.sessions = [chat("a", asks: "Allow npm test?", in: w, at: 1)]
        #expect(here.open(app.sessions[0], at: .pane(.zero)))
        let card = try #require(here.card)
        #expect(!card.isGroup && card.allow?.title == "Allow")
        try await waitFor { card.allow?.isEnabled == true }
        app.upsert(chat("b", asks: "Allow npm test?", in: w, at: 2))
        try await waitFor { card.members.count == 2 }
        #expect(card.allow?.title == "Allow All" && card.allow?.isEnabled == false)
        try await waitFor { card.allow?.isEnabled == true }
        var gone = app.sessions[0]
        gone.status = .working
        app.upsert(chat("c", asks: "Allow npm test?", in: w, at: 3))
        app.upsert(gone)
        try await waitFor { here.card?.members.map(\.id) == ["b", "c"] }

        here.card?.onEnd(.apart)
        #expect(here.card?.isGroup == false && here.card?.counter?.stringValue == "1 of 2")
        try await goAway(here)
    }
}
