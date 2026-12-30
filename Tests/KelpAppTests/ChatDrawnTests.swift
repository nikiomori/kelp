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

    /// The page moves once as a message is sent, by the message and the room for what the agent does, and then only as
    /// words come: not as the agent begins, nor as its answer is over, whether its status says so first or its file.
    @Test(arguments: [(false, nil), (true, nil), (false, "larger")])
    func nothingMovesAsATurnBeginsAndEnds(fileFirst: Bool, size: String?) async throws {
        TextSize.apply(size)
        defer { TextSize.apply(nil) }
        let chat = try await longChat(20, works: true), model = chat.model, before = talk(20, works: true).turns
        func place(_ step: () -> Void) async throws -> CGFloat {
            step()
            try await chat.rest()
            return try #require(chat.place(of: "Do 19"))
        }
        let asked = Turn(id: "ask", role: .user, text: "Go on")
        var answer = Turn(id: "last", role: .agent, text: "It is done.")
        (answer.ended, answer.over) = (Date(), true)
        func reads(_ more: [Turn]) { model.show(.init(turns: before + more, more: false, known: true)) }
        func isNow(_ status: AgentStatus) { model.app.sessions[0].status = status }

        let rested = try await place {}, sent = try await place { model.sending = ["Go on"] }
        #expect(rested - sent > 60)
        let begun = [try await place { isNow(.working) }, try await place { reads([asked]) }]
        #expect(begun.allSatisfy { abs($0 - sent) < 0.5 }, "sent at \(sent), then \(begun)")
        let said = try await place {
            model.app.land(ConversationEvent(session: "a", version: "1", saying: answer.text))
        }
        #expect(sent - said > 20)
        var ended: [CGFloat] = []
        if fileFirst { ended.append(try await place { reads([asked, answer]) }) }
        ended += [try await place { isNow(.done) }, try await place { reads([asked, answer]) }]
        #expect(ended.allSatisfy { abs($0 - said) < 0.5 }, "said at \(said), then \(ended)")
        #expect(model.answers["last"] != nil && !model.showsWork)
    }

    /// What is opened at the end of the page grows there, and what was pressed stays under the pointer: also where it
    /// grows bit by bit, so that the end is still in sight after the first, and as it shuts.
    @Test func whatIsOpenedAtTheEndMovesNothing() async throws {
        let chat = try await longChat(20, works: true), model = chat.model
        var turns = talk(20, works: true).turns
        turns[58].files = [.init(path: "/p/a.swift", added: 9, removed: 0)]   // in the last work
        model.show(.init(turns: turns, more: false, known: true))
        let opened = model.opened("q19"), file = "/p/a.swift"
        opened.lists = true
        func change(_ lines: Int, _ words: String = "let a = 1") -> [Hunk] {
            let lines = (0..<lines).map { _ in DiffLine(kind: .add, text: words) }
            return [Hunk(header: "", oldStart: 1, newStart: 1, lines: lines)]
        }
        func places(_ hunks: [Hunk]?) async throws -> [CGFloat] {
            try await chat.places {
                model.unfolds { opened.changes[file] = hunks }
                try await chat.rest()
            }
        }
        try await chat.rest()
        let start = chat.now
        #expect(start.toEnd <= chat.scroll.bounds.height + 1)
        #expect(try await places(change(4, wrapped + wrapped)) == [], "as it opens")
        #expect(chat.now.drawn > start.drawn + 60)
        #expect(try await places(nil) == [], "as it shuts")
        #expect(chat.now.drawn == start.drawn)
        opened.changes[file] = change(1)   // the page follows its end
        try await chat.rest()
        for lines in 2...6 { #expect(try await places(change(lines)) == [], "with \(lines) lines") }
    }

    /// Nor does a step move the page: its command takes a line more as it opens, and what came of it is there later.
    @Test func aStepOpenedAtTheEndMovesNothing() async throws {
        let chat = try await longChat(20, works: true), model = chat.model, page = chat.scroll.contentView
        var turns = talk(20, works: true).turns
        turns[58].steps = [.init(tool: "Bash", detail: wrapped, id: "s")]
        model.show(.init(turns: turns, more: false, known: true))
        func press(_ words: String) throws {
            chat.view.layoutSubtreeIfNeeded()
            try #require(spoken(in: chat.view).last { $0.spokenWords == words }).spokenPress()
        }
        model.unfold("w19")
        try await chat.rest()
        try press("Read 1 file")
        try await chat.rest()
        page.scroll(to: NSPoint(x: 0, y: page.documentRect.maxY - page.bounds.height))
        chat.scroll.reflectScrolledClipView(page)
        #expect(try await waitFor(5) { chat.latest == nil })
        let start = chat.now
        #expect(
            try await chat.places {
                try press(wrapped)
                try await chat.rest()
            } == [])
        #expect(chat.now.drawn > start.drawn + Metrics.pageInset)
    }

    /// A chat that fits its pane is followed as it outgrows it, also after something on it was opened and shut.
    @Test func whatOutgrowsThePaneIsFollowed() async throws {
        let chat = try await longChat(1, height: 200), model = chat.model
        func say(_ lines: Int) {
            var turns = talk(1).turns
            turns[1].text = (1...lines).map { "- Line \($0)" }.joined(separator: "\n")
            model.show(.init(turns: turns, more: false, known: true))
        }
        say(8)
        try await chat.rest()
        let short = chat.now.drawn
        say(9)
        try await chat.rest()
        let line = chat.now.drawn - short, field = chat.view.frame.height - chat.scroll.bounds.height
        say(8)
        chat.window.setContentSize(NSSize(width: 500, height: short + field + line - Metrics.pageInset / 2))
        try await chat.rest()
        #expect(chat.now.drawn == chat.scroll.bounds.height)   // all of it is in sight
        model.unfolds {}
        try await chat.rest()
        for lines in [9, 10] {
            say(lines)
            try await chat.rest()
        }
        #expect(chat.now.drawn > chat.scroll.bounds.height && chat.latest == nil)
        #expect(abs(chat.now.toEnd - chat.scroll.bounds.height) < 1)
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
        #expect(chat.now.drawn > start.drawn + 3000, "\(start), then \(chat.now)")
        #expect(abs(chat.now.toEnd - start.toEnd - 15 * 390) < 1, "\(start), then \(chat.now)")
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
        let rows = Rows(), handle = ChatScroll.Handle(), (window, scroll) = try pageOfRows(rows, handle)
        let page = scroll.contentView
        func move(to place: CGFloat) {
            page.scroll(to: NSPoint(x: 0, y: place))
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        }
        move(to: 1500)
        #expect(rows.asked.isEmpty)
        // One move right after another, though not each time on a busy Mac.
        for turn in 1...20 where rows.asked.isEmpty { move(to: 1500 - CGFloat(turn) * 40) }
        #expect(rows.asked.first.map { $0 > 0 } == true && page.bounds.minY > 2 * page.bounds.height)
        // The way of a jump isn't the swipe's that comes right after it, and End jumps by hand.
        rows.asked = []
        page.scroll(to: NSPoint(x: 0, y: 4500))
        move(to: 4495)
        #expect(rows.asked.isEmpty)
        move(to: 500)
        #expect(rows.asked.allSatisfy { $0 < 2 })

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

    /// A page that is laid out anew, which can take two steps, shows all there was before: it isn't at its end for that.
    @Test func aPageInChangeIsNotAtItsEnd() throws {
        let handle = ChatScroll.Handle(), (window, scroll) = try pageOfRows(Rows(), handle), page = scroll.contentView
        page.scroll(to: NSPoint(x: 0, y: page.documentRect.maxY - page.bounds.height))
        #expect(handle.isAtEnd)
        handle.stays()
        #expect(!handle.isAtEnd)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(handle.isAtEnd)
    }

    /// A page 6000 high in a window nobody sees, drawn.
    private func pageOfRows(_ rows: Rows, _ handle: ChatScroll.Handle) throws -> (NSWindow, NSScrollView) {
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: RowsView(rows: rows, handle: handle))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return (window, try #require(view.allSubviews(of: NSScrollView.self).first))
    }

    /// A text at the page's top stays there as the chat changes over it, also one that had no height yet.
    @Test(arguments: [CGFloat(0), 20]) func theTextAtTheTopStays(height: CGFloat) throws {
        let handle = ChatScroll.Handle(), (window, scroll) = try pageOfRows(Rows(), handle), page = scroll.contentView
        let inside = try #require(scroll.allSubviews(of: ChatScroll.Inside.self).first),
            text = NSTextField(labelWithString: "Line")
        text.frame = NSRect(x: 0, y: 1500, width: 100, height: height)
        inside.superview?.superview?.addSubview(text)
        page.scroll(to: NSPoint(x: 0, y: 1500))
        handle.stays()
        text.frame = NSRect(x: 0, y: 1700, width: 100, height: 20)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(page.bounds.minY == 1700)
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
            // At the end of what is drawn the page stops, and doesn't run on as more comes, be it the last of it. Nor
            // is it at the chat's end and back in one go, which would blink.
            #expect(!model.onPage.contains("109"))
            for turn in 0..<20 where !model.onPage.contains("109") {
                let place = try #require(chat.place(of: read)), way = Int32(chat.now.toEnd - start.toEnd)
                let places = try await chat.places {
                    try await chat.wheel(-way)
                    try await chat.rest()
                }
                #expect(abs((chat.place(of: read) ?? 0) - place + CGFloat(way)) < 1, "turn \(turn)")
                #expect(places.allSatisfy { $0 - chat.now.top < 1 }, "turn \(turn)")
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
        case .foldsAbove, .foldsHalf, .foldsAll, .saidWhole:
            app.sessions[0].status = .done
            chat.model.show(longTurn(over: true))
        }
        #expect(try await waitFor(5) { abs(chat.now.drawn - drawn) > 100 })
        let now = try #require(chat.field(change == .foldsAll ? "Last 0" : read))
        #expect(change == .foldsAll ? now > 0 && now < 200 : abs(now - place) < 1, "\(change): \(place) to \(now)")
    }

    /// A message at the page's top is changed there, one the user went to or one they see at the chat's end: its box
    /// doesn't open over the page. The box left, the message is where it was.
    @Test(arguments: [false, true]) func aMessageIsChangedInSight(atEnd: Bool) async throws {
        let chat = try await longChat(20), model = chat.model,
            (turn, words) = atEnd ? ("q18", "Do 18") : ("q10", "Do 10")
        if atEnd {
            let place = try #require(chat.field(words))
            chat.window.setContentSize(NSSize(width: 500, height: 400 + 30 - place))
        } else {
            model.seeks = turn
        }
        #expect(try await waitFor(5) { (0..<50).contains(chat.field(words) ?? -1) })
        try await chat.rest()
        let place = try #require(chat.field(words)), drawn = chat.now.drawn
        model.editing = ChatEdit(turn: turn, place: .start, draft: ChatDraft(text: words), rest: nil)
        #expect(try await waitFor(5) { chat.inUse != nil && chat.now.drawn > drawn + place })
        let box = try #require(chat.field(words))
        #expect(box >= 0 && box < place + 1, "\(place), then \(box)")
        model.editing = nil
        #expect(try await waitFor(5) { chat.now.drawn == drawn })
        #expect(abs((chat.field(words) ?? 0) - place) < 1)
    }

    /// In the middle of a long text the line at the page's top stays there as the pane gets narrower. The page stands on
    /// whole pixels: between two, the text would be blurred, and creep with each thing said.
    @Test func theLineAtTheTopStays() async throws {
        let long = "\(wrapped). \(wrapped)", chat = try await longChat(20, long), page = chat.scroll.contentView
        func text() -> NSRect { chat.frame(of: "\(long) 10") ?? .zero }
        try await chat.wheel(Int32(page.bounds.minY - text().minY) - 20)
        try await chat.rest()
        let before = text(), part = (page.bounds.minY - before.minY) / before.height
        #expect(part > 0.1 && part < 0.9)
        chat.window.setContentSize(NSSize(width: 300, height: 400))
        #expect(try await waitFor(5) { text().height > before.height + 20 })
        #expect(abs(page.bounds.minY - text().minY - part * text().height) < 1)
        let pixels = page.bounds.minY * chat.window.backingScaleFactor
        #expect(pixels == pixels.rounded())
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
        if let size {
            chat.window.setContentSize(size)
        } else {
            chat.model.app.sessions[0].status = .done
            chat.model.show(longTurn(over: true))
        }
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

    /// Who goes up from the chat's end slowly, on a trackpad, isn't held there by what is said on their way. Who rests a
    /// little over it still follows it.
    @Test(arguments: [false, true]) func theEndHoldsWhoRestsThere(rests: Bool) async throws {
        let chat = try await longChat(20), start = chat.now, moves = rests ? 1 : 6
        for move in 1...moves {
            try await chat.drag(3, move == 1 ? .began : .changed)
            if rests {
                try await chat.drag(0, .ended)
                try await chat.rest(0.5)
            }
            chat.model.show(talk(20 + move))
            #expect(try await waitFor(5) { chat.model.onPage.contains("\(19 + move)") })
        }
        let now = chat.now, top = rests ? now.drawn - start.toEnd : start.top - 3 * CGFloat(moves)
        #expect(abs(now.top - top) < 1 && (chat.latest == nil) == rests, "\(start), then \(now)")
    }

    /// What the user gives the agent, a message or a review, takes them to the chat's end from wherever they read, be
    /// the end drawn or not. They follow it from there.
    @Test(arguments: [(20, false), (140, false), (140, true)])
    func whatIsGivenIsSeen(from message: Int, isReview: Bool) async throws {
        let chat = try await longChat(150), model = chat.model, start = chat.now
        model.seeks = "q\(message)"
        #expect(try await waitFor(5) { model.onPage.contains("\(message)") && chat.latest != nil })
        try await chat.rest()
        if isReview {
            model.app.given.took(CommentSend(id: "w", session: "a"))
        } else {
            model.app.given.took(SessionSend(id: "a", text: "Go on"))
        }
        #expect(try await waitFor(5) { abs(chat.now.toEnd - start.toEnd) < 1 && chat.latest == nil })
        model.show(talk(151))
        #expect(try await waitFor(5) { model.onPage.contains("150") && abs(chat.now.toEnd - start.toEnd) < 1 })
    }

    /// With less motion the page is at a message at once, be it near enough to slide to.
    @Test func withLessMotionNothingSlides() async throws {
        Motion.pinned = true
        defer { Motion.pinned = nil }
        let chat = try await longChat(20)
        let places = try await chat.places {
            chat.model.seeks = "q0"
            #expect(try await waitFor(5) { chat.now.top < 100 })
            try await chat.rest()
        }
        #expect(places.count == 1, "\(places)")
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

    /// Where these words are in what is drawn, by the view they are selected in.
    func frame(of words: String) -> NSRect? {
        view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> NSView? {
            view.accessibilityValue() as? String == words ? view : view.subviews.lazy.compactMap(find).first
        }
        return find(view).map { $0.convert($0.bounds, to: scroll.documentView) }
    }
    /// How far below the page's top they are.
    func field(_ words: String) -> CGFloat? { frame(of: words).map { $0.minY - scroll.documentVisibleRect.minY } }

    /// How far below the page's top the message or answer that says `words` is. nil when it isn't drawn.
    func place(of words: String) -> CGFloat? {
        view.layoutSubtreeIfNeeded()
        let page = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        let said = [words, "You: \(words)"]   // by the agent, or by the user
        return spoken(in: view).first {
            // A message's mark at the side, a button, says the same.
            said.contains($0.spokenWords ?? "") && $0.value(forKey: "accessibilityRole") as? String != "AXButton"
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

    /// Waits until nothing moves any more, for that many seconds.
    func rest(_ seconds: Double = 0) async throws {
        var last = now, still = 0, since = ContinuousClock.now
        #expect(
            try await waitFor(60) {
                (still, since) = now == last ? (still + 1, since) : (0, .now)
                last = now
                return still > 9 && since.duration(to: .now) > .seconds(seconds)
            })
    }

    /// Where the page has been meanwhile, one place after another.
    func places(_ work: () async throws -> Void) async throws -> [CGFloat] {
        nonisolated(unsafe) var places: [CGFloat] = []   // posted on this thread, as the page moves
        let page = scroll.contentView, moved = NSView.boundsDidChangeNotification
        let watch = NotificationCenter.default.addObserver(forName: moved, object: page, queue: nil) { _ in
            MainActor.assumeIsolated { if places.last != page.bounds.minY { places.append(page.bounds.minY) } }
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        try await work()
        return places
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

    /// Moves two fingers on a trackpad, and the page with them.
    func drag(_ up: Int32, _ phase: NSEvent.Phase) async throws {
        let page = scroll.contentView, before = page.bounds.minY
        scroll.scrollWheel(with: try KelpAppTests.wheel(phase, 0, up: up))
        #expect(try await waitFor(5) { page.bounds.minY == before - CGFloat(up) })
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
