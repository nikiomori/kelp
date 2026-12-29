import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import KelpApp
@testable import KelpKit

// How much of a long chat is drawn.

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

extension OneAtATime {
    /// `count` questions, each answered, after some work for it when the agent `works`, which made its page of `pages`.
    private func talk(
        _ count: Int, _ words: String = "Line", works: Bool = false, pages: [Int: ArtifactItem] = [:]
    ) -> SessionConversation.Conversation {
        let turns = (0..<count).flatMap { number -> [Turn] in
            let made = pages[number].map { [SessionConversation.Page(item: $0, doing: .editing)] }
            let work = Turn(id: "w\(number)", role: .did, text: "Read 1 file", pages: made)
            var answer = Turn(id: "\(number)", role: .agent, text: "\(words) \(number)")
            if works { answer.ended = Date() }
            return [Turn(id: "q\(number)", role: .user, text: "Do \(number)")] + (works ? [work] : []) + [answer]
        }
        return .init(turns: turns, more: false, known: true)
    }

    /// A chat of `count` questions in a window nobody sees, drawn.
    private func longChat(
        _ count: Int, _ words: String = "Line", works: Bool = false, pages: [Int: ArtifactItem] = [:],
        height: CGFloat = 400
    ) async throws -> LongChat {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        if !pages.isEmpty {
            app.extensions.reload()   // Files draws them
            _ = app.part { ChatPageShots(folder: tmp(), wait: 60) }
        }
        model.show(talk(count, words, works: works, pages: pages))
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 500, height: height), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let keys = ChatField.Handle()
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: keys))
        view.sizingOptions = []
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let scroll = try #require(
            view.allSubviews(of: NSScrollView.self).max { $0.frame.height < $1.frame.height })
        #expect(try await waitFor(5) { model.onPage.contains("\(count - 1)") })
        return LongChat(model: model, keys: keys, window: window, view: view, scroll: scroll)
    }

    /// A long chat opens with its end alone. A message far above is drawn once it is gone to, or a word of it is found,
    /// and is there at once. One that is drawn is slid to. Each stays there as more of the chat comes over it.
    @Test(arguments: [(20, true), (20, false), (120, false)])
    func thePageGoesToAMessage(_ message: Int, finds: Bool) async throws {
        let chat = try await longChat(150), model = chat.model, isFar = message == 20
        #expect(model.onPage.count < 40 && model.onPage.contains("120") && !model.onPage.contains("100"))
        if finds { await model.search("Line \(message)") } else { model.seeks = "q\(message)" }
        // A message has some room over it.
        let top = finds ? 0..<300 : 0..<CGFloat(100), words = finds ? "Line \(message)" : "Do \(message)"
        if isFar {
            #expect(try await waitFor(5) { chat.place(of: words) != nil })
            #expect(top.contains(chat.place(of: words) ?? -1))
            #expect(try await waitFor(5) { !model.onPage.contains("120") && chat.latest != nil })
        }
        #expect(try await waitFor(5) { model.onPage.contains("\(message - 1)") })
        try await chat.rest()
        #expect(top.contains(chat.place(of: words) ?? -1))
        guard !finds else { return }
        // Scrolled away from, it is gone to again.
        try await chat.wheel(-300)
        #expect(try await waitFor(5) { !top.contains(chat.place(of: words) ?? 0) })
        model.seeks = "q\(message)"
        #expect(try await waitFor(5) { top.contains(chat.place(of: words) ?? -1) })
    }

    /// Scrolled up, more of it comes over the page, be it at rest or not. What it shows moves by the wheel alone.
    @Test func whatComesOverThePageMovesNothing() async throws {
        let chat = try await longChat(150), start = chat.now
        for turn in 0..<15 {
            // Where less than a turn is drawn over the page, the turn would end at the top: more is a moment away.
            #expect(try await waitFor(5) { chat.now.top >= 390 })
            let before = chat.now
            try await chat.wheel(390)
            guard turn >= 10 else { continue }   // further than was drawn at first
            try await chat.rest()
            #expect(abs(chat.now.toEnd - before.toEnd - 390) < 1, "turn \(turn): \(before), then \(chat.now)")
        }
        #expect(
            chat.now.drawn > start.drawn + 3000 && abs(chat.now.toEnd - start.toEnd - 15 * 390) < 1,
            "\(start), then \(chat.now)")
    }

    /// A swipe glides as far with more coming over the page on its way as in a chat that is all there. It ends on the
    /// last page that is drawn before: a slow Mac may draw more too late for one that goes on from there.
    @Test func whatComesOverThePageLeavesASwipeAlone() async throws {
        let chat = try await longChat(150), start = chat.now, way = try await chat.swipe()
        #expect(way < start.top && chat.now.drawn > start.drawn && chat.model.onPage.count < 150)
        try await chat.climb(to: 0)
        #expect(chat.model.onPage.count == 150)
        try await chat.rest()
        try await chat.wheel(-30_000)
        try await chat.rest()
        let whole = try await chat.swipe()
        #expect(abs(chat.now.toEnd - start.toEnd - whole) < 1 && abs(way - whole) < 5, "\(way), and \(whole)")
    }

    /// More comes while the page rests, some pages before it is needed. None does at the chat's end, where the page
    /// moves with each thing said.
    @Test func moreIsDrawnWhileThePageRests() async throws {
        let chat = try await longChat(150, height: 900), answers = chat.model.onPage.count, said = ContinuousClock.now
        chat.model.show(talk(151))
        #expect(try await waitFor(5) { said.duration(to: .now) > .seconds(1) })
        #expect(chat.model.onPage.count == answers + 1 && chat.model.onPage.contains("150"))
        let start = chat.now
        try await chat.wheel(400)
        #expect(try await waitFor(8) { chat.now.top >= 6 * chat.scroll.contentView.bounds.height })
        #expect(abs(chat.now.toEnd - start.toEnd - 400) < 1)
    }

    /// A swipe asks at its start for all it will come by, which a slow move doesn't. On its way to a message the page
    /// asks for nothing until it has rested there, and in a tab that isn't shown not at all. A closed one doesn't live
    /// on in what waits for the page to rest.
    @Test func aSwipeAsksForAllItComesBy() async throws {
        let rows = Rows(), handle = ChatScroll.Handle()
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: RowsView(rows: rows, handle: handle))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let scroll = try #require(view.allSubviews(of: NSScrollView.self).first), page = scroll.contentView
        func move(to place: CGFloat) {
            page.scroll(to: NSPoint(x: 0, y: place))
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        }
        move(to: 1500)
        #expect(rows.asked.isEmpty)
        // One move right after another, though not each time on a busy Mac.
        for turn in 1...20 where rows.asked.isEmpty { move(to: 1500 - CGFloat(turn) * 40) }
        #expect(rows.asked.first.map { $0 > 0 } == true && page.bounds.minY > 2 * page.bounds.height)

        var asked: Int?
        rows.asked = []
        handle.goes { asked = rows.asked.count }
        page.scroll(to: NSPoint(x: 0, y: 500))
        #expect(try await waitFor(5) { !rows.asked.isEmpty })
        #expect(asked == 0)

        var chat: Rows? = Rows()
        weak let kept = chat
        handle.goes { [chat] in _ = chat }
        chat = nil
        #expect(kept != nil)
        window.contentView = nil   // another tab is shown, or this one is closed
        #expect(kept == nil)
        rows.asked = []
        let hidden = ContinuousClock.now
        #expect(try await waitFor(5) { hidden.duration(to: .now) > .seconds(1) })
        #expect(rows.asked.isEmpty)
    }

    /// In a chat that shows translated, what is still to come is translated before it comes. Else each text would
    /// change as it is read, and move those under it.
    @Test func whatComesOverThePageIsTranslated() async throws {
        let chat = try await longChat(150, "The queue was stuck because of a lost connection, in step"),
            model = chat.model
        model.reads = .init(identifier: "ru")
        model.translator = { lines, _ in lines.map { AttributedString(String($0.characters).uppercased()) } }
        model.translate(all: true)
        let far = try #require(model.turns.first { $0.id == "60" })
        #expect(try await waitFor(8) { model.translation(of: far) != nil })
        #expect(
            !model.onPage.contains("60")
                && model.translation(of: far)?.blocks?.first?.words.hasPrefix("THE QUEUE") == true)
    }

    /// What the agent says, and a message that goes past the page's top, leave the rest of the chat as it is drawn. A
    /// part of it that is drawn asks for what is opened there.
    @Test func wordsAndMessagesThatPassDrawNoPartAgain() async throws {
        let chat = try await longChat(15, works: true), model = chat.model, start = chat.now
        model.app.land(ConversationEvent(session: "a", version: "1"))
        #expect(model.openedParts.count == 15)
        try await chat.wheel(600)
        try await chat.rest()
        model.openedParts = [:]
        try await chat.wheel(-300)
        try await chat.rest()
        #expect(abs(chat.now.toEnd - start.toEnd - 300) < 1 && model.openedParts.isEmpty)
        model.app.land(ConversationEvent(session: "a", version: "1", saying: "Looking at the queue"))
        #expect(try await waitFor(5) { chat.now.drawn > start.drawn })
        #expect(model.openedParts.isEmpty)
        model.show(talk(16, works: true))
        #expect(try await waitFor(5) { !model.openedParts.isEmpty })
    }

    /// Back at the end after a look at the start, the chat lets go of what is far above with the next thing said. The
    /// end stays in sight.
    @Test func whatIsFarAboveGoesAtTheEnd() async throws {
        let chat = try await longChat(150), model = chat.model, start = chat.now
        try await chat.climb(to: 5)
        try await chat.rest()
        try await chat.wheel(-30_000)
        #expect(try await waitFor(5) { abs(chat.now.toEnd - start.toEnd) < 1 })
        #expect(chat.now.drawn > start.drawn * 3)
        model.show(talk(151))
        #expect(try await waitFor(5) { model.onPage.contains("150") && chat.now.drawn < start.drawn * 1.5 })
        try await chat.rest()
        #expect(abs(chat.now.toEnd - start.toEnd) < 1 && !model.onPage.contains("100"))
    }

    /// Under a message far above, which is drawn with what is around it alone, the chat goes on as the user goes down:
    /// what they see moves by the wheel alone. "Latest" goes to its end at once. The end is followed again there.
    @Test(arguments: [true, false]) func theChatGoesOnUnderAMessageFarAbove(byHand: Bool) async throws {
        let chat = try await longChat(110), model = chat.model, start = chat.now, read = "Do 40"
        if byHand { await model.search("Line 40") } else { model.seeks = "q40" }
        #expect(try await waitFor(5) { model.onPage.contains("40") && !model.onPage.contains("90") })
        try await chat.rest()
        if byHand {
            nonisolated(unsafe) var lowest: CGFloat = 0   // posted on this thread, as the page moves
            let page = chat.scroll.contentView, moved = NSView.boundsDidChangeNotification
            let watch = NotificationCenter.default.addObserver(forName: moved, object: page, queue: nil) { _ in
                MainActor.assumeIsolated { lowest = max(lowest, page.bounds.minY) }
            }
            defer { NotificationCenter.default.removeObserver(watch) }
            // At the end of what is drawn the page stops, and doesn't run on as more comes, be it the last of it. Nor
            // is it at the chat's end and back in one go, which would blink.
            #expect(!model.onPage.contains("109"))
            for turn in 0..<20 where !model.onPage.contains("109") {
                let place = try #require(chat.place(of: read)), way = Int32(chat.now.toEnd - start.toEnd)
                try await chat.wheel(-way)
                try await chat.rest()
                #expect(abs((chat.place(of: read) ?? 0) - place + CGFloat(way)) < 1, "turn \(turn)")
                #expect(lowest - chat.now.top < 1, "turn \(turn)")
            }
            try await chat.wheel(-30_000)
        } else {
            try #require(chat.latest).spokenPress()
        }
        #expect(
            try await waitFor(5) {
                model.onPage.contains("109") && model.onPage.contains("40") == byHand
                    && abs(chat.now.toEnd - start.toEnd) < 1
            })
        model.show(talk(111))
        #expect(try await waitFor(5) { model.onPage.contains("110") && abs(chat.now.toEnd - start.toEnd) < 1 })
    }

    /// Home goes to the chat's start, and End from there to its end. Neither is drawn before.
    @Test func homeAndEndGoToWhatIsNotDrawn() async throws {
        let chat = try await longChat(150), model = chat.model, start = chat.now
        let page = try #require(chat.keys.behind)
        #expect(page.scroll(#selector(NSResponder.scrollToBeginningOfDocument(_:)), model))
        #expect(try await waitFor(5) { model.onPage.contains("0") && !model.onPage.contains("149") })
        try await chat.rest()
        #expect(chat.now.top < 100)
        #expect(page.scroll(#selector(NSResponder.scrollToEndOfDocument(_:)), model))
        #expect(try await waitFor(5) { model.onPage.contains("149") && abs(chat.now.toEnd - start.toEnd) < 1 })
    }

    /// A page called "Page", 50 points tall. Until its picture is there it has the room of a tall one.
    private func page() throws -> ArtifactItem {
        let file = tmp().appendingPathComponent("page.html")
        try "<body style='margin:0;height:50px'>Words".write(to: file, atomically: true, encoding: .utf8)
        return ArtifactItem(slug: "p", type: "page", title: "Page", created: 0, target: file.path)
    }

    /// The picture of a page over what is read comes in while more of the chat is drawn over both. Neither moves it.
    @Test func aPictureThatComesInAsMoreIsDrawnMovesNothing() async throws {
        let chat = try await longChat(80, works: true, pages: [62: try page()]), read = "Do 63"
        #expect(chat.page?.height == Metrics.chatPage)
        try await chat.wheel(Int32(60 - (try #require(chat.place(of: read)))))
        #expect(try await waitFor(5) { abs((chat.place(of: read) ?? 0) - 60) < 1 })
        var places: [CGFloat] = []
        #expect(
            try await waitFor(60) {
                places.append(chat.place(of: read) ?? 0)
                return chat.now.top >= 6 * chat.scroll.contentView.bounds.height && chat.page?.height == 50
            })
        #expect(places.allSatisfy { abs($0 - places[0]) < 1 }, "\(places)")
    }

    /// What the user works in stays while they are at the chat's end, however far above it is: a page, or a message
    /// they change. Once they have left it, it goes with what else is there. The page is a picture on the way back.
    @Test(arguments: [true, false]) func whatTheUserWorksInIsNotLetGoOf(isPage: Bool) async throws {
        let pages = [5: try page()], chat = try await longChat(100, works: true, pages: pages), start = chat.now
        let model = chat.model
        model.seeks = "q5"
        #expect(try await waitFor(60) { chat.page?.height == 50 })
        try await chat.rest()
        #expect(chat.inUse == nil)
        if isPage {
            try #require(chat.page).element.spokenPress()
        } else {
            model.editing = ChatEdit(turn: "q5", place: .start, draft: ChatDraft(text: "Do it"), rest: nil)
        }
        #expect(try await waitFor(5) { chat.inUse != nil })
        let inUse = try #require(chat.inUse)
        #expect(inUse is PageWeb == isPage)
        try #require(chat.latest).spokenPress()
        #expect(try await waitFor(5) { abs(chat.now.toEnd - start.toEnd) < 1 })
        model.show(talk(101, works: true, pages: pages))
        #expect(try await waitFor(5) { model.onPage.contains("100") })
        try await chat.rest()
        #expect(chat.inUse === inUse && model.onPage.contains("50"))

        if isPage { try press(53, "\u{1B}", on: inUse) } else { model.editing = nil }
        #expect(try await waitFor(5) { chat.inUse == nil })
        model.show(talk(102, works: true, pages: pages))
        #expect(try await waitFor(5) { !model.onPage.contains("50") })
        try FileManager.default.removeItem(atPath: try #require(pages[5]).target)   // it isn't drawn a second time
        model.seeks = "q5"
        #expect(try await waitFor(5) { chat.page?.height == 50 })
    }

    /// Twenty questions, and one more that takes thirty steps, a line after each. Then comes an answer of forty lines.
    private func longTurn(answered: Bool = true, over: Bool = false) -> SessionConversation.Conversation {
        let work = (0..<30).flatMap { [("d\($0)", "Read 1 file"), ("s\($0)", "Way \($0)")] }.map {
            Turn(id: $0, role: $0.hasPrefix("d") ? .did : .agent, text: $1)
        }
        var answer = Turn(id: "last", role: .agent, text: longAnswer)
        if over { (answer.ended, answer.over) = (Date(), true) }
        let asked = [Turn(id: "ask", role: .user, text: "Go on")] + work + (answered ? [answer] : [])
        return .init(turns: talk(20, wrapped).turns + asked, more: false, known: true)
    }

    private enum Change: CaseIterable { case longerAbove, foldsAbove, foldsHalf, foldsAll, saidWhole, narrower }

    /// What the user reads further up stays where it is, in the very layout that changes the chat over it: a message
    /// there gets longer (a picture comes, or a translation), the turn ends and its work folds, also with half of that
    /// on the page, or as the words the agent was saying become its answer, or the pane gets narrower. Where all that
    /// was on the page has folded, the answer comes up to it.
    @Test(arguments: Change.allCases) private func whatTheUserReadsStays(_ change: Change) async throws {
        let chat = try await longChat(20, wrapped), app = chat.model.app
        app.sessions[0].status = .working
        chat.model.show(longTurn(answered: change != .saidWhole))
        if change == .saidWhole { app.land(ConversationEvent(session: "a", version: "1", saying: longAnswer)) }
        let (read, at): (String, CGFloat) =
            switch change {
            case .longerAbove, .narrower: ("Way 12", 40)
            case .foldsAbove, .saidWhole: ("Last 10", 40)
            case .foldsHalf: ("Last 0", 200)
            case .foldsAll: ("Way 5", 40)
            }
        #expect(try await waitFor(5) { chat.field(read) != nil })
        for _ in 0..<5 where abs((chat.field(read) ?? 0) - at) > 1 {
            try await chat.wheel(Int32(at - (try #require(chat.field(read)))))
            try await chat.rest()
        }
        let place = try #require(chat.field(read)), drawn = chat.now.drawn
        #expect(abs(place - at) < 2)
        switch change {
        case .longerAbove:
            var longer = longTurn()
            let above = try #require(longer.turns.firstIndex { $0.id == "s5" })
            longer.turns[above].text += String(repeating: "\n\nMore", count: 10)
            chat.model.show(longer)
        case .narrower: chat.window.setContentSize(NSSize(width: 300, height: 400))
        case .foldsAbove, .foldsHalf, .foldsAll, .saidWhole: chat.model.show(longTurn(over: true))
        }
        #expect(try await waitFor(5) { abs(chat.now.drawn - drawn) > 100 })
        let now = try #require(chat.field(change == .foldsAll ? "Last 0" : read))
        #expect(change == .foldsAll ? now > 0 && now < 200 : abs(now - place) < 1, "\(change): \(place) to \(now)")
    }

    /// Who reads along at the chat's end stays at it, in the very layout in which the turn's work folds over the
    /// answer, or the pane gets narrower or lower.
    @Test(arguments: [nil, NSSize(width: 300, height: 400), NSSize(width: 500, height: 200)])
    func theEndStaysInSight(size: NSSize?) async throws {
        let chat = try await longChat(20, wrapped)
        chat.model.app.sessions[0].status = .working
        chat.model.show(longTurn())
        #expect(try await waitFor(5) { chat.field("Last 39") != nil })
        func now() -> [CGFloat] { [chat.now.drawn, chat.scroll.documentVisibleRect.height] }
        let before = now()
        if let size { chat.window.setContentSize(size) } else { chat.model.show(longTurn(over: true)) }
        #expect(try await waitFor(5) { zip(now(), before).contains { abs($0 - $1) > 100 } })
        #expect(chat.now.drawn - chat.scroll.documentVisibleRect.maxY < 1)
    }

    /// Who comes back to the chat's end in the very moment more is said follows it again.
    @Test func theEndIsFollowedAgainAsMoreIsSaid() async throws {
        let chat = try await longChat(20), start = chat.now, page = chat.scroll.contentView
        try await chat.wheel(500)
        #expect(try await waitFor(5) { chat.latest != nil })
        chat.model.show(talk(30))   // isn't laid out yet
        page.scroll(to: NSPoint(x: 0, y: page.documentRect.maxY - page.bounds.height))
        chat.scroll.reflectScrolledClipView(page)
        #expect(try await waitFor(5) { chat.model.onPage.contains("29") })
        #expect(try await waitFor(5) { abs(chat.now.toEnd - start.toEnd) < 1 && chat.latest == nil })
    }

    /// Nor does what is said below while the user reads further up, and what no longer fits at the start, be it drawn
    /// or not.
    @Test(arguments: [150, 25]) func whatIsSaidBelowThePageMovesNothing(count: Int) async throws {
        let chat = try await longChat(count), start = chat.now, read = "Do \(count - 10)"
        try await chat.wheel(500)
        #expect(try await waitFor(5) { abs(chat.now.toEnd - start.toEnd - 500) < 1 })
        let place = try #require(chat.place(of: read))
        chat.model.show(.init(turns: Array(talk(count + 10).turns.dropFirst(20)), more: true, known: true))
        #expect(
            try await waitFor(5) {
                chat.model.onPage.contains("\(count + 9)") && chat.now.drawn > start.drawn + 400
            })
        #expect(abs((chat.place(of: read) ?? 0) - place) < 1)
    }
}

private let longAnswer = (0..<40).map { "Last \($0)" }.joined(separator: "\n\n")
/// Takes more lines in a narrower pane.
private let wrapped = "The queue was stuck: a file that had failed went back to its end and not its start, in step"

/// What was asked for, in parts of what is drawn.
@MainActor private final class Rows { var asked: [CGFloat] = [] }

private struct RowsView: View {
    let rows: Rows, handle: ChatScroll.Handle

    var body: some View {
        ScrollView {
            Color.clear.frame(width: 100, height: 6000)
                .background { ChatScroll(handle: handle, away: true) { rows.asked.append($1) } }
        }
    }
}

/// A chat drawn in a window of its own.
@MainActor private struct LongChat {
    let model: ChatModel, keys: ChatField.Handle, window: NSWindow, view: NSView, scroll: NSScrollView

    /// How much is drawn, and how far below its start the page begins and over its end.
    var now: (drawn: CGFloat, top: CGFloat, toEnd: CGFloat) {
        view.layoutSubtreeIfNeeded()
        let drawn = scroll.documentView?.frame.height ?? 0, top = scroll.documentVisibleRect.minY
        return (drawn, top, drawn - top)
    }

    /// How far below the page's top these words are, by the view they are selected in.
    func field(_ words: String) -> CGFloat? {
        view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSView? {
            view.accessibilityValue() as? String == words ? view : view.subviews.lazy.compactMap(find).first
        }
        return find(view).map {
            $0.convert($0.bounds, to: scroll.documentView).minY - scroll.documentVisibleRect.minY
        }
    }

    /// How far below the page's top the message or answer that says `words` is. nil when it isn't drawn.
    func place(of words: String) -> CGFloat? {
        view.layoutSubtreeIfNeeded()
        let page = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        return spoken(in: view).first {
            // A message's mark at the side, a button, says the same.
            $0.spokenWords == words && $0.value(forKey: "accessibilityRole") as? String != "AXButton"
        }.map { page.maxY - $0.spokenFrame.maxY }
    }

    /// The picture of its page, or the room for it, and how tall that is.
    var page: (element: NSObject, height: CGFloat)? {
        view.layoutSubtreeIfNeeded()
        return spoken(in: view).first { $0.spokenWords == "Page" }.map { ($0, $0.spokenFrame.height.rounded()) }
    }
    /// The way back to the chat's end, which is there away from it.
    var latest: NSObject? {
        view.layoutSubtreeIfNeeded()
        return spoken(in: view).first { $0.spokenWords?.hasSuffix("Latest") == true }
    }
    /// What in the chat has the keys.
    var inUse: NSView? {
        view.layoutSubtreeIfNeeded()
        return (window.firstResponder as? NSView).flatMap { $0.isDescendant(of: scroll) ? $0 : nil }
    }

    /// Goes up to a message by way of others: each is near to what is drawn, which stays.
    func climb(to turn: Int) async throws {
        for turn in [125, 100, 75, 50, 25, turn] {
            model.seeks = "q\(turn)"
            #expect(try await waitFor(5) { model.onPage.contains("\(turn)") })
        }
        #expect(model.onPage.contains("149"))
    }

    /// Waits until nothing moves any more.
    func rest() async throws {
        var last = now, still = 0
        #expect(
            try await waitFor(60) {
                still = now == last ? still + 1 : 0
                last = now
                return still > 9
            })
    }

    /// Turns the wheel up. A turn the page doesn't follow (seen on CI) is made again, as a hand would: after a second's
    /// looks, as a busy Mac takes longer to draw what came before, and follows then.
    func wheel(_ points: Int32) async throws {
        let event = try #require(
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: points, wheel2: 0, wheel3: 0))
        let turn = try #require(NSEvent(cgEvent: event)), before = now.toEnd
        var looks = 0
        _ = try await waitFor(60) {
            if now.toEnd != before { return true }
            if looks % 20 == 0 { scroll.scrollWheel(with: turn) }
            looks += 1
            return false
        }
    }

    /// Swipes up, lifts the fingers and waits until the page has glided out. How far it came, which goes by the times
    /// of the moves alone, however long they take here.
    func swipe() async throws -> CGFloat {
        let before = now.toEnd, began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        for (step, phase) in ([.began, .changed, .changed, .changed, .changed, .ended] as [NSEvent.Phase]).enumerated()
        {
            let time = began + UInt64(step) * 16_000_000
            scroll.scrollWheel(with: try KelpAppTests.wheel(phase, 0, up: phase == .ended ? 0 : 112, time: time))
        }
        #expect(try await waitFor(60) { now.toEnd != before })
        try await rest()
        return now.toEnd - before
    }
}
