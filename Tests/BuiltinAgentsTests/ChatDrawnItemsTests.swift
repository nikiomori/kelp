import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

// Which of a long chat's items are drawn.

private typealias Turn = SessionConversation.Turn
private func say(_ place: Int) -> Turn { .init(id: "\(place)", role: .agent, text: "Line \(place)") }
/// `count` items, of which those at `asked` are the user's messages.
private func items(_ count: Int, asked: [Int] = []) -> [ChatItem] {
    (0..<count).map { .turn(asked.contains($0) ? .init(id: "\($0)", role: .user, text: "Do \($0)") : say($0)) }
}

/// The last items, from the start of a message that isn't far above them.
@Test(
    arguments: [
        (0, [], 0), (10, [], 0), (60, [], 0), (200, [], 140), (200, [0, 100, 190], 100), (200, [80], 140),
        (200, [140], 140)
    ] as [(Int, [Int], Int)])
func aLongChatIsDrawnFromNearItsEnd(count: Int, asked: [Int], start: Int) {
    #expect(ChatDrawn().start(in: items(count, asked: asked)) == start)
}

@Test func whereAChatIsDrawnFromStaysAsMoreIsSaid() {
    var drawn = ChatDrawn()
    let all = items(500)
    drawn.keep(Array(all.prefix(200)), atEnd: true)
    #expect(drawn.start(in: all) == 140)
    drawn.keep(Array(all.prefix(300)), atEnd: true)
    #expect(drawn.start(in: all) == 140)
    drawn.keep(all, atEnd: false)   // the user reads further up
    #expect(drawn.start(in: all) == 140)
    drawn.keep(all, atEnd: true)
    #expect(drawn.start(in: all) == 440)
    drawn.grow(all)
    #expect(drawn.start(in: all) == 420)
}

/// What the page goes to is drawn with a page on each side of it, unless it is drawn already. What was drawn goes when
/// it is far from there, unless it is to stay. From there more comes on both sides, up to the chat's ends.
@Test func aMessageIsDrawnWithWhatIsAroundIt() {
    var drawn = ChatDrawn()
    let all = items(500)
    drawn.keep(all, atEnd: true)
    for (turn, keeps, wasDrawn, range) in [
        ("450", false, true, 440..<500), ("400", false, false, 340..<500), ("100", false, false, 40..<160),
        ("200", false, false, 40..<260), ("499", false, false, 439..<500), ("100", true, false, 40..<500)
    ] as [(String, Bool, Bool, Range<Int>)] {
        let was = drawn.reach(turn, in: all, keeps: keeps)
        #expect(was == wasDrawn && drawn.range(in: all) == range, "\(turn)")
    }
    drawn = ChatDrawn()
    drawn.reach("100", in: all)
    for (down, range) in [(true, 40..<180), (false, 20..<180), (false, 0..<180), (false, 0..<180), (true, 0..<200)] {
        drawn.grow(all, down: down)
        drawn.keep(all, atEnd: false)
        #expect(drawn.range(in: all) == range && drawn.isCut)
    }
    // More is said meanwhile: it isn't drawn before the user comes to it.
    #expect(drawn.range(in: items(600)) == 0..<200)
    for _ in 0..<15 { drawn.grow(all, down: true) }
    #expect(drawn.range(in: all) == 0..<500 && !drawn.isCut)
}

/// What comes next as the user goes up, or down from a message far above. Not all that is left.
@Test(
    arguments: [
        (40, nil, []), (100, nil, Array(0..<40)), (500, nil, Array(200..<440)),
        (500, "100", Array(0..<40) + Array(160..<400))
    ] as [(Int, String?, [Int])])
func whatIsNotDrawnComesNext(count: Int, gone: String?, ahead: [Int]) {
    var drawn = ChatDrawn()
    if let gone { drawn.reach(gone, in: items(count)) }
    #expect(drawn.ahead(in: items(count)).map(\.id) == ahead.map(String.init))
}

/// Work that is over folds, and with it where the chat was drawn from. More read of its start moves nothing either.
@Test func whereAChatIsDrawnFromOutlastsAFoldAndMoreRead() {
    let ask = Turn(id: "q", role: .user, text: "Do it"), did = Turn(id: "d", role: .did, text: "")
    let work = [ask, did] + (0..<200).map(say), answer = Turn(id: "a", role: .agent, text: "Done.")
    var drawn = ChatDrawn()
    let open = ChatItem.all(work, [:])
    drawn.keep(open, atEnd: true)
    #expect(open[drawn.start(in: open)].id == "140")
    let over = ChatItem.all(work + [answer], ["a": ChatAnswer(ended: Date(), began: nil)])
    #expect(over.map(\.id) == ["q", "work a", "a"] && drawn.start(in: over) == 0)
    #expect(drawn.start(in: ChatItem.all((300..<400).map(say) + work, [:])) == open.count - 60 + 100)
    // It was drawn from the middle of what is one line now: what was said before is drawn then.
    let folded = ChatItem.all((300..<400).map(say) + work + [answer], ["a": ChatAnswer(ended: Date(), began: nil)])
    #expect(folded.count == 103 && drawn.start(in: folded) == 43)
}

/// Read again, a chat keeps its oldest turns, which no longer fit, unless there is a gap after them. Thousands aren't
/// kept.
@Test(
    arguments: [
        (0..<5, false, 3..<8, 0..<8, false), (0..<5, true, 3..<8, 0..<8, true), (0..<5, false, 6..<8, 6..<8, true),
        (0..<5, false, 0..<8, 0..<8, true), (3..<5, false, 0..<8, 0..<8, true),
        (0..<1500, false, 1400..<1600, 400..<1600, true)
    ] as [(Range<Int>, Bool, Range<Int>, Range<Int>, Bool)])
@MainActor func aChatKeepsWhatNoLongerFits(
    was: Range<Int>, had: Bool, read: Range<Int>, shown: Range<Int>, more: Bool
) {
    let model = ChatModel(id: "a", app: BareApp().app)
    model.show(.init(turns: was.map(say), more: had, known: true))
    model.show(.init(turns: read.map(say), more: true, known: true))
    #expect(model.turns.map(\.id) == shown.map(String.init) && model.conversation?.more == more)
}

/// More of the start is asked for with room for all that is here, or none of it would come.
@Test @MainActor func moreOfTheStartIsMoreThanIsHere() async throws {
    let model = ChatModel(id: "a", app: BareApp().app), text = String(repeating: "a", count: 90_000)
    let turns = (0..<4).map { Turn(id: "\($0)", role: .agent, text: text) }
    model.show(.init(turns: turns, more: true, known: true))
    let reading = Task { await model.loadEarlier() }
    #expect(try await waitFor { model.limit > 4 * text.count })
    reading.cancel()
}
