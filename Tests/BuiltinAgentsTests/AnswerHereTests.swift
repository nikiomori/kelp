import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private func chat(
    _ id: String, _ status: AgentStatus = .waiting, asks summary: String = "", choices: [String]? = nil,
    in workspace: String = "w", at: TimeInterval = 0
) -> Session {
    var s = Session(id: id, worktreeId: workspace, cwd: "/", command: "claude", agent: "claude", status: status)
    s.summary = summary
    s.choices = choices
    s.statusAt = Date(timeIntervalSince1970: at)
    return s
}

/// The card over the pane in front answers a chat that waits on a permission or on answers to click, and not the chat
/// on screen, finished work, a question in words, or a question it already answered while its agent hasn't moved on.
@MainActor
@Test(
    arguments: [
        (chat("q", asks: "Allow npm test?"), nil, [], true),
        (chat("q", asks: "Which layout?", choices: ["Grid", "List"]), nil, [], true),
        (chat("q", asks: "Which layout?"), nil, [], false),   // a question in words: its chat takes the answer
        (chat("q", .done, asks: "Release notes updated"), nil, [], false),
        (chat("q", .error, asks: "Build failed"), nil, [], false),
        (chat("q", asks: "Allow npm test?"), TabURI.session("q"), [], false),   // its pane is on screen
        (chat("q", asks: "Allow npm test?"), nil, [chat("q", asks: "Allow npm test?")], false),
        (chat("q", asks: "Allow git push?"), nil, [chat("q", asks: "Allow npm test?")], true),   // asked again
        (chat("q", asks: "Allow npm test?", at: 9), nil, [chat("q", asks: "Allow npm test?")], true)   // in its words
    ] as [(Session, String?, [Session], Bool)])
func theCardAnswersAChatThatAsks(s: Session, onScreen: String?, answered: [Session], takes: Bool) {
    let keys = Set(answered.map(AnswerHere.key))
    #expect(AnswerHere.asking([s], onScreen: onScreen, answered: keys).map(\.id) == (takes ? ["q"] : []))
}

/// The oldest question comes first, as in the ⇧⌘U queue.
@MainActor @Test func theCardTakesTheOldestQuestionFirst() {
    let chats = [chat("new", asks: "Allow npm test?", at: 2), chat("old", asks: "Allow git push?", at: 1)]
    #expect(AnswerHere.asking(chats, onScreen: nil, answered: []).map(\.id) == ["old", "new"])
}

extension OneAtATime {
    /// One card at a time: it counts the chats that ask, ‹ › and ⇧⌘U step through them, and answering one shows the
    /// next. A question answered elsewhere gives way, and the card goes once none asks; no notification repeats the
    /// question it shows meanwhile.
    @Test func theCardStepsThroughTheChatsThatAskAndGoesOnceNoneDoes() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let app = rig.app, here = AnswerHere(app), w = rig.workspace.id
        let pane = NSRect(x: 0, y: 0, width: 600, height: 400)
        app.sessions = [
            chat("a", asks: "Allow npm test?", in: w, at: 1), chat("b", asks: "Allow rm -rf build?", in: w, at: 2),
            chat("c", .done, asks: "Release notes updated", in: w, at: 0)
        ]
        #expect(!here.open(app.sessions[2], at: .pane(pane)))   // finished work is gone to
        #expect(here.open(app.sessions[0], at: .pane(pane)) && here.card?.session == "a")
        #expect(app.workbench.answering == "a" && app.workbench.seesQuestion(of: "a"))
        #expect(!app.workbench.seesQuestion(of: "b"))
        here.card?.step?(1)
        #expect(here.card?.session == "b" && app.workbench.answering == "b")
        #expect(here.open(app.sessions[2], at: .pane(pane)) && here.card?.session == "a")   // ⇧⌘U again: the next, round
        here.card?.onEnd(.answered)
        #expect(here.card?.session == "b")   // though a's agent hasn't moved on yet
        app.sessions[1].status = .working   // b answered in its terminal
        try await waitFor { here.card == nil }
        #expect(app.workbench.answering == nil)

        app.sessions[0].summary = "Allow git push?"   // a asks again
        #expect(here.open(app.sessions[0], at: .pane(pane)) && here.card?.question == "Allow git push?")
        app.sessions[0].summary = "Allow git push --force?"   // and again, with the card up: it shows the new one
        try await waitFor { here.card?.question == "Allow git push --force?" }
        here.card?.onEnd(.later)
        #expect(here.card == nil && app.workbench.answering == nil && app.sessions[0].status == .waiting)
    }

    /// In Kelp, the card's way to the chat reads Go to Chat; over another app it still opens Kelp.
    @Test func theCardGoesToTheChatInKelp() {
        let app = AppModel(), asks = chat("a", asks: "Allow npm test?")
        defer { StripCard.kelpInFront = { NSApp.isActive } }
        for (front, words) in [(true, "Go to Chat"), (false, "Open in Kelp")] {
            StripCard.kelpInFront = { front }
            let card = StripCard(asks, app: app, fullScreen: false) { _ in }
            let footer = card.footer(.permission).subviews.compactMap { ($0 as? NSButton)?.title }
            #expect(footer.contains(words), "\(footer)")
            card.close()
        }
    }

    /// ⇧⌘U hands a chat that asks to the card over the pane in front, and you stay where you are. A chat the card
    /// doesn't take is gone to, as is the chat last prompted when none needs you.
    @Test func shiftCmdUAnswersAChatThatAsksWhereYouAre() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig()
        let app = rig.app, bench = app.workbench, main = MainWindowController(app: app)
        defer { withExtendedLifetime(main) { rig.done() } }
        main.showWorkspace(rig.workspace.id)
        let area = try #require(main.editors.current)
        let file = area.layout.add(TabURI.file(rig.repo + "/f.txt"))
        var offered: [String] = [], places: [NSRect] = [], takes = true
        bench.answerHere = { s, place in
            offered.append(s.id)
            if case .pane(let pane) = place { places.append(pane) }
            return takes
        }
        app.upsert(chat("q", asks: "Allow npm test?", in: rig.workspace.id))
        try await waitFor { bench.paneInFront != nil }   // once the pane is drawn
        bench.showNextNeedingAttention()
        #expect(offered == ["q"] && places.count == 1)   // with where the pane in front stands
        #expect(bench.focusedTab == file.uri)
        takes = false
        bench.showNextNeedingAttention()
        try await waitFor { bench.focusedTab == TabURI.session("q") }
        app.upsert(chat("q", .working, in: rig.workspace.id))
        area.layout.select(file.id)
        bench.lastPrompted = "q"
        offered = []
        bench.showNextNeedingAttention()
        try await waitFor { bench.focusedTab == TabURI.session("q") }
        #expect(offered.isEmpty)
    }
}
