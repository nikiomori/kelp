import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// While the user is at a web page: a chat that asks shows its question beside its icon, and finished work is counted at
// the top of the window.

/// The main window with a page and four chats, the first of which is the one in sight, and Kelp in front as far as they
/// know.
@MainActor private final class PageRig {
    let halves: HalvesRig, notifier: Notifier
    var app: AppModel { halves.app }
    var bench: Workbench { halves.bench }
    var cards: [StripPanel] { halves.window.childWindows?.compactMap { $0 as? StripPanel } ?? [] }

    init(_ sight: Sight = .both) throws {
        halves = try HalvesRig()
        notifier = Notifier(app: halves.app)
        notifier.isAnyoneHere = { true }
        app.notifier = notifier
        app.sessions = (1...4).map {
            var chat = Session(id: "s\($0)", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude")
            (chat.title, chat.titleManual, chat.status) = ("Chat \($0)", true, .working)
            return chat
        }
        bench.open(TabURI.session("s1"))
        halves.see(sight)
        bench.webHasKeys = sight != .chats
        bench.windowInFront = { [weak halves] in halves?.window }
    }
    /// The chat comes to this, and its news goes the usual way.
    func now(_ chat: Int, _ status: AgentStatus, _ words: String, limit: Bool = false) {
        (app.sessions[chat - 1].status, app.sessions[chat - 1].summary) = (status, words)
        app.sessions[chat - 1].statusAt = Date(timeIntervalSince1970: TimeInterval(chat))
        if limit { app.sessions[chat - 1].limitHit = LimitHit(kind: "5-hour", resets: "3:40pm", at: Date()) }
        notifier.tell(app.sessions[chat - 1], turn: nil)
    }
    func end() {
        app.part { AnswerHere(self.app) }.close()
        halves.see(.chats)
        halves.end()
    }
}

/// What the user is at when a chat has something to say, and where it says it.
private struct Moment: CustomTestStringConvertible, Sendable {
    enum Said { case beside, counted, told }
    enum Front { case kelp, film, otherApp }
    let testDescription: String, sight: Sight, status: AgentStatus, said: Said
    var keysInPage = true, front = Front.kelp, isHere = true, limit = false, inFocusMode = false, followed = false

    init(
        _ words: String, _ sight: Sight, _ status: AgentStatus, _ said: Said, keysInPage: Bool = true,
        front: Front = .kelp, isHere: Bool = true, limit: Bool = false, inFocusMode: Bool = false,
        followed: Bool = false
    ) {
        (testDescription, self.sight, self.status, self.said) = (words, sight, status, said)
        (self.keysInPage, self.front, self.isHere) = (keysInPage, front, isHere)
        (self.limit, self.inFocusMode, self.followed) = (limit, inFocusMode, followed)
    }
    static let all = [
        Self("finished, at a page alone", .web, .done, .counted),
        Self("finished, at a page beside the chat", .both, .done, .counted),
        Self("failed, at a page", .both, .error, .counted),
        Self("finished, in the chat beside a page", .both, .done, .told, keysInPage: false),
        Self("finished, with only the chats", .chats, .done, .told, keysInPage: false),
        Self("finished, with nobody at the Mac", .both, .done, .told, isHere: false),
        Self("finished, its pull request followed", .both, .done, .told, followed: true),
        Self("finished, in Focus Mode", .both, .done, .told, inFocusMode: true),
        Self("finished, in another app", .both, .done, .told, front: .otherApp),
        Self("finished, while a film fills the screen", .both, .done, .counted, front: .film),
        Self("asks, at a page", .both, .waiting, .beside),
        Self("asks, at a page alone", .web, .waiting, .beside),
        Self("asks, in the chat beside a page", .both, .waiting, .told, keysInPage: false),
        Self("asks, with only the chats", .chats, .waiting, .told, keysInPage: false),
        Self("asks, while a film fills the screen", .both, .waiting, .told, front: .film),
        Self("asks what next at a plan limit", .both, .waiting, .told, limit: true)
    ]
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct AskedAtAPage {
        @Test(arguments: Moment.all)
        private func whatAChatSaysGoesWhereTheUserIs(moment: Moment) throws {
            let rig = try PageRig(moment.sight)
            defer { rig.end() }
            var beside: [String] = []
            rig.bench.answerHere = { chat, place in
                if case .beside = place { beside.append(chat.id) }
                return true
            }
            rig.bench.webHasKeys = moment.keysInPage
            rig.bench.inFocusMode = moment.inFocusMode
            rig.notifier.isAnyoneHere = { moment.isHere }
            let film = NSWindow()
            rig.bench.windowInFront = { [weak halves = rig.halves] in
                switch moment.front {
                case .kelp: halves?.window
                case .film: film
                case .otherApp: nil
                }
            }
            if moment.followed {
                rig.app.sessions[1].follow = .init(number: 8, title: "Mail", url: "u", base: "main", project: "a")
            }
            rig.now(2, moment.status, "Allow npm test?", limit: moment.limit)
            #expect(beside == (moment.said == .beside ? ["s2"] : []))
            #expect((rig.notifier.posted["s2"] != nil) == (moment.said == .told))
        }

        /// With nobody at the Mac, a notification calls them too, and so it does when the card can't take the question.
        @Test func aQuestionNobodySeesIsANotificationToo() throws {
            let rig = try PageRig()
            defer { rig.end() }
            var takes = true
            rig.bench.answerHere = { _, _ in takes }
            rig.notifier.isAnyoneHere = { false }
            rig.now(2, .waiting, "Allow npm test?")
            #expect(rig.notifier.posted["s2"] != nil)
            (rig.notifier.isAnyoneHere, takes) = ({ true }, false)
            rig.now(3, .waiting, "Allow npm test?")
            #expect(rig.notifier.posted["s3"] != nil)
        }

        /// A turn that ended with a question (Codex, whether to build its plan) is told as that, not as finished too.
        @Test func aTurnThatEndsWithAQuestionIsNotFinished() async throws {
            let rig = try PageRig(.chats), app = rig.app
            defer { rig.end() }
            for chat in [1, 2] {
                app.sessions[chat].statusAt = Date(timeIntervalSinceNow: -60)   // a shorter turn isn't told
                let before = app.sessions[chat]
                (app.sessions[chat].status, app.sessions[chat].unread) = (.done, true)
                rig.notifier.statusChanged(app.sessions[chat], before)
            }
            app.sessions[1].status = .waiting
            #expect(try await waitFor(10) { rig.notifier.posted["s3"] != nil })
            #expect(rig.notifier.posted["s2"] == nil)
        }

        /// An agent may say that it asks before it says what. It is told a moment later, in the words that came by
        /// then, unless it has its answer.
        @Test func aQuestionIsToldInTheWordsThatCameAfterIt() async throws {
            let rig = try PageRig(), app = rig.app
            defer { rig.end() }
            var told: [String: String] = [:]
            rig.bench.answerHere = { chat, _ in
                told[chat.id] = chat.summary
                return true
            }
            for chat in [2, 1] {
                let before = app.sessions[chat]
                app.sessions[chat].status = .waiting
                rig.notifier.statusChanged(app.sessions[chat], before)
            }
            #expect(told.isEmpty)
            (app.sessions[1].summary, app.sessions[1].choices) = ("Which limit?", ["Three", "Five"])
            app.sessions[2].status = .working
            #expect(try await waitFor(10) { !told.isEmpty })
            #expect(told == ["s2": "Which limit?"])
        }

        /// The chat in front of the user gets no banner, so VoiceOver says what it came to, once.
        @Test func whatTheChatInSightCameToIsSaid() throws {
            let rig = try PageRig(.chats), app = rig.app
            defer { rig.end() }
            var said: [String] = []
            rig.notifier.looksAt = { $0.id == "s1" }
            rig.notifier.speak = { said.append($0) }
            func now(_ chat: Int, _ status: AgentStatus, _ words: String) {
                let before = app.sessions[chat]
                (app.sessions[chat].status, app.sessions[chat].summary) = (status, words)
                app.sessions[chat].unread = status == .done
                rig.notifier.statusChanged(app.sessions[chat], before)
                rig.notifier.statusChanged(app.sessions[chat], app.sessions[chat])   // told again, it is no news
            }
            for chat in [0, 1] {
                now(chat, .waiting, "Allow npm test?")
                now(chat, .working, "")
                now(chat, .done, "What it said before")
            }
            #expect(said == ["Chat 1 needs you: Allow npm test?", "Chat 1 finished"])
        }

        /// Held while the user types, news is counted at the top too if they are at a page by then, and else told.
        @Test(arguments: [true, false]) func whatWasHeldIsToldWhereTheUserIs(atPage: Bool) throws {
            let rig = try PageRig(), app = rig.app, notifier = rig.notifier
            defer { rig.end() }
            (app.sessions[1].status, app.sessions[2].status) = (.done, .done)
            notifier.held = Array(app.sessions[1...2])
            app.sessions[2].status = .working   // it went on meanwhile
            rig.bench.webHasKeys = atPage
            notifier.releaseHeld()
            #expect(notifier.held.isEmpty && notifier.posted.keys.sorted() == (atPage ? [] : ["s2"]))
        }

        /// What finished and was paused since, as an idle agent is, is news still. What was read on the phone is none.
        @Test func newsIsWhatNobodyRead() throws {
            let rig = try PageRig(), app = rig.app
            defer { rig.end() }
            for chat in [1, 2] { (app.sessions[chat].status, app.sessions[chat].unread) = (.done, true) }
            rig.notifier.held = Array(app.sessions[1...2])
            app.sessions[1].status = .paused
            app.sessions[2].unread = false
            #expect(rig.notifier.stillNews().map(\.id) == ["s2"])
        }

        /// The card stands under the pill that names the chat, and beside its row once the list is there. It counts the
        /// chats that ask, and leaves the keys where they are.
        @Test func aQuestionStandsUnderItsName() async throws {
            let rig = try PageRig(.web), app = rig.app, here = app.part { AnswerHere(app) }
            defer { rig.end() }
            let main = rig.halves.main, list = main.sidebar, card = try #require(list.listCard)
            #expect(main.dock.isOut)
            func row() -> SidebarCell? {
                (0..<list.outline.numberOfRows).lazy
                    .compactMap { list.outline.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell }
                    .first { $0.node.kind == .agent("s3") }
            }
            #expect(try await waitFor { row() != nil })
            rig.halves.lay()
            rig.now(3, .waiting, "Allow npm test?")
            let asked = try #require(rig.cards.first), window = rig.halves.window
            #expect(try await waitFor { !main.agents.isHidden })
            rig.halves.lay()
            func inWindow(_ view: NSView) -> NSRect { window.convertToScreen(view.convert(view.bounds, to: nil)) }
            let under = try #require(rig.bench.sideOnScreen("s3")), pill = inWindow(main.agents)
            #expect(under.maxX + Metrics.gapWide == pill.minX && under.maxY < pill.minY && under.maxY > pill.minY - 24)
            main.peek(main.left)
            let place = try #require(rig.bench.sideOnScreen("s3")), icon = inWindow(try #require(row()).slot)
            #expect(place.contains(icon) && place.maxX == inWindow(card).maxX)
            main.endPeek()
            #expect(rig.bench.sideOnScreen("s3") == under)
            #expect(here.card?.session == "s3" && rig.bench.answering == "s3" && here.isBeside && !asked.isKeyWindow)
            #expect(asked.parent === rig.halves.window && rig.notifier.posted.isEmpty)
            Mutes.mute(["s4"], until: Mutes.forever, in: app)
            rig.now(4, .waiting, "Allow ls?")   // muted: it isn't counted
            rig.now(2, .waiting, "Which one do you want?")   // in words: it is answered in its chat
            #expect(try await waitFor { here.card?.counter?.stringValue == "2 of 2" })
            here.card?.onEnd(.answered)
            #expect(here.card?.session == "s2")
            here.card?.onEnd(.later)
            #expect(here.card == nil && rig.bench.answering == nil && app.sessions[1].status == .waiting)
        }

        /// The same permission asked again in a turn is another question, and is said at once in its own words.
        @Test func theSameWordsAgainAreAnotherQuestion() throws {
            let rig = try PageRig(), app = rig.app, here = app.part { AnswerHere(app) }
            defer { rig.end() }
            rig.now(3, .waiting, "Allow npm test?")
            here.card?.onEnd(.answered)
            #expect(here.card == nil)
            var works = app.sessions[2]
            works.status = .working   // with the words of its last question
            app.sessions[2].statusAt = .now
            rig.notifier.statusChanged(app.sessions[2], works)
            #expect(here.card?.session == "s3" && here.card?.question == "Allow npm test?")
        }

        /// A question put off with Later doesn't come back by itself, until its reminder is due. ⇧⌘U still has it.
        @Test func aQuestionPutOffWaits() throws {
            let rig = try PageRig(), app = rig.app, here = app.part { AnswerHere(app) }
            defer { rig.end() }
            rig.now(3, .waiting, "Allow npm test?")
            here.card?.onEnd(.later)
            rig.now(4, .waiting, "Allow ls?")
            #expect(here.card?.session == "s4" && here.card?.counter?.stringValue != "2 of 2")
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            #expect(here.card?.session == "s4")
            here.card?.onEnd(.answered)
            #expect(here.card == nil)
            app.sessions[3].status = .working
            rig.bench.showNextNeedingAttention()
            #expect(here.card?.session == "s3" && !here.isBeside)
            here.card?.onEnd(.later)
            #expect(rig.bench.asksBeside(app.sessions[2]) && here.card?.session == "s3" && here.isBeside)
        }

        /// ⇧⌘U is about the question that shows. One asked in words is answered in its chat, though another asked first.
        @Test func theKeyTakesTheQuestionThatShows() async throws {
            let rig = try PageRig(), app = rig.app, here = app.part { AnswerHere(app) }
            defer { rig.end() }
            rig.now(3, .waiting, "Allow npm test?")
            here.card?.onEnd(.later)
            rig.now(4, .waiting, "Which one do you want?")
            #expect(here.card?.session == "s4")
            rig.bench.showNextNeedingAttention()
            #expect(try await waitFor { rig.bench.focusedTab == TabURI.session("s4") } && here.card == nil)
        }

        /// With the chats in a window of their own, the card stands at the window that has the pages, once that has the
        /// keys, whether other chats stay there or none.
        @Test(arguments: [true, false]) func theCardStaysWithThePages(othersStay: Bool) async throws {
            let rig = try PageRig(.web), app = rig.app, main = rig.halves.main
            defer { rig.end() }
            if othersStay {
                app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "b", path: "/tmp/atlas/b"))
                _ = main.editors.loadedBehind("b")
            }
            rig.bench.moveToOwnWindow("a")
            #expect(try await waitFor { rig.bench.activeWindow !== rig.halves.window })
            #expect(!rig.bench.placeInFront)
            main.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
            #expect(rig.bench.placeInFront)
            rig.now(3, .waiting, "Allow npm test?")
            #expect(rig.cards.count == 1)
            app.part { AnswerHere(app) }.close()
            rig.bench.returnToMain("a")
        }

        /// It goes along when its chat's row moves, and goes once its chat is in sight.
        @Test func itFollowsItsChat() async throws {
            let rig = try PageRig(.web), here = rig.app.part { AnswerHere(rig.app) }
            defer { rig.end() }
            rig.now(3, .waiting, "Allow npm test?")
            let card = try #require(rig.cards.first), window = rig.halves.window, was = card.frame
            rig.halves.see(.both)   // the list is open again
            rig.bench.webHasKeys = true
            #expect(
                try await waitFor {
                    NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)   // an event
                    let icon = rig.bench.sideOnScreen("s3") ?? .zero
                    return card.frame.minX > was.minX
                        && card.frame == StripPanel.frame(was.size, beside: icon, in: window.frame)
                })
            rig.bench.open(TabURI.session("s3"))
            #expect(try await waitFor { here.card == nil })
        }

        /// It steps aside while another app is in front, and ⇧⌘U brings it over the page with the keys.
        @Test func itWaitsForTheUserToComeBack() throws {
            let rig = try PageRig(), app = rig.app, here = app.part { AnswerHere(app) }
            defer { rig.end() }
            rig.now(3, .waiting, "Allow npm test?")
            #expect(here.card != nil)
            NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
            #expect(here.card == nil && rig.bench.answering == nil)
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            #expect(here.card?.session == "s3" && here.isBeside)
            rig.bench.showNextNeedingAttention()
            #expect(here.card?.session == "s3" && !here.isBeside)
            here.card?.onEnd(.later)
            app.sessions[2].status = .working
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            #expect(here.card == nil)
        }

        /// A chat stands where its icon or its row is, or where what it's folded in is, and with the list put away at
        /// the window's edge.
        @Test func aChatStandsWhereItsRowIs() async throws {
            let rig = try PageRig(.chats), main = rig.halves.main, list = main.sidebar
            defer { rig.end() }
            func place(_ key: String) -> NSRect? {
                guard let node = list.node(key) else { return nil }
                let row = list.outline.row(forItem: node)
                return row < 0
                    ? nil
                    : rig.halves.window.convertToScreen(list.outline.convert(list.outline.rect(ofRow: row), to: nil))
            }
            #expect(try await waitFor { place("a:s2") != nil })
            #expect(rig.bench.sideOnScreen("s2") == place("a:s2"))
            list.outline.collapseItem(list.node("p:r1"))
            #expect(rig.bench.sideOnScreen("s2") == place("p:r1"))
            rig.halves.main.left.item.isCollapsed = true
            rig.halves.lay()
            let edge = try #require(rig.bench.sideOnScreen("s2")), window = rig.halves.window.frame
            #expect(edge.minX == window.minX && edge.maxY < window.maxY && edge.width == 0)
        }
    }
}

/// Beside the icon, their tops in line, and all of it inside the window.
@MainActor
@Test(arguments: [
    (NSRect(x: 108, y: 700, width: 60, height: 50), NSPoint(x: 176, y: 650)),
    (NSRect(x: 108, y: 120, width: 60, height: 50), NSPoint(x: 176, y: 108)),   // near the bottom
    (NSRect(x: 108, y: 880, width: 60, height: 50), NSPoint(x: 176, y: 792)),   // over the top
    (NSRect(x: 700, y: 700, width: 200, height: 50), NSPoint(x: 792, y: 650))   // no room at its right
])
func aCardStandsBesideAnIcon(icon: NSRect, at: NSPoint) {
    let window = NSRect(x: 100, y: 100, width: 1000, height: 800)
    let card = StripPanel.frame(NSSize(width: 300, height: 100), beside: icon, in: window)
    #expect(card == NSRect(origin: at, size: NSSize(width: 300, height: 100)))
}
