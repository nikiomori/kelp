import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// While the user is at a web page: a chat that asks shows its question beside its icon, and finished work waits for a
// pause.

/// A window with the keys, which a test's own never has.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

/// The main window with a page and four chats, the first of which is the one in sight, and Kelp in front as far as they
/// know.
@MainActor private final class PageRig {
    let halves: HalvesRig, notifier: Notifier
    var app: AppModel { halves.app }
    var bench: Workbench { halves.bench }
    /// What the news card was asked to tell, and whether it does.
    var told: [(chats: [String], watched: Bool)] = [], tells = true
    var cards: [StripPanel] { halves.window.childWindows?.compactMap { $0 as? StripPanel } ?? [] }

    init(_ sight: Sight = .both, stub: Bool = false) throws {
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
        if stub {
            bench.tellNews = { [weak self] chats, watched in
                self?.told.append((chats.map(\.id), watched))
                return self?.tells == true
            }
        }
        notifier.followPage()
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
        app.part { NewsCard(self.app) }.close()
        halves.see(.chats)
        halves.end()
    }
}

/// What the user is at when a chat has something to say, and where it says it.
private struct Moment: CustomTestStringConvertible, Sendable {
    enum Said { case beside, held, told }
    enum Front { case kelp, film, otherApp }
    let testDescription: String, sight: Sight, status: AgentStatus, said: Said
    var keysInPage = true, front = Front.kelp, holds = true, limit = false

    init(
        _ words: String, _ sight: Sight, _ status: AgentStatus, _ said: Said, keysInPage: Bool = true,
        front: Front = .kelp, holds: Bool = true, limit: Bool = false
    ) {
        (testDescription, self.sight, self.status, self.said) = (words, sight, status, said)
        (self.keysInPage, self.front, self.holds, self.limit) = (keysInPage, front, holds, limit)
    }
    static let all = [
        Self("finished, at a page alone", .web, .done, .held),
        Self("finished, at a page beside the chat", .both, .done, .held),
        Self("failed, at a page", .both, .error, .held),
        Self("finished, in the chat beside a page", .both, .done, .told, keysInPage: false),
        Self("finished, with only the chats", .chats, .done, .told, keysInPage: false),
        Self("finished, with the setting off", .both, .done, .told, holds: false),
        Self("finished, in another app", .both, .done, .told, front: .otherApp),
        Self("finished, while a film fills the screen", .both, .done, .held, front: .film),
        Self("asks, at a page", .both, .waiting, .beside),
        Self("asks, at a page alone", .web, .waiting, .beside),
        Self("asks, with the setting off", .both, .waiting, .beside, holds: false),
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
            let rig = try PageRig(moment.sight, stub: true)
            defer { rig.end() }
            var beside: [String] = []
            rig.bench.answerHere = { chat, place in
                if case .beside = place { beside.append(chat.id) }
                return true
            }
            rig.bench.webHasKeys = moment.keysInPage
            rig.app.settings.apply([SettingKeys.holdBanners.key: .bool(moment.holds)])
            let film = NSWindow()
            rig.bench.windowInFront = { [weak halves = rig.halves] in
                switch moment.front {
                case .kelp: halves?.window
                case .film: film
                case .otherApp: nil
                }
            }
            rig.now(2, moment.status, "Allow npm test?", limit: moment.limit)
            #expect(beside == (moment.said == .beside ? ["s2"] : []))
            #expect(rig.notifier.held.map(\.id) == (moment.said == .held ? ["s2"] : []))
            #expect((rig.notifier.posted["s2"] != nil) == (moment.said == .told))
        }

        /// With nobody at the Mac, a notification calls them too, and so it does when the card can't take the question.
        @Test func aQuestionNobodySeesIsANotificationToo() throws {
            let rig = try PageRig(stub: true)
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

        /// What finished is told in one card at the next pause, and only what is still news then.
        @Test func aPauseTellsWhatFinished() async throws {
            let rig = try PageRig(stub: true), app = rig.app, notifier = rig.notifier
            defer { rig.end() }
            rig.now(2, .done, "The export works")
            rig.now(3, .error, "No space left")
            notifier.releaseHeld()   // no key for a while, or another workspace: no pause
            #expect(rig.told.isEmpty && notifier.held.count == 2)
            Notifications.pause(app, watched: true)
            #expect(rig.told.map(\.chats) == [["s2", "s3"]] && rig.told[0].watched && notifier.held.isEmpty)

            rig.now(2, .done, "Again")
            app.sessions[1].status = .working   // it went on meanwhile
            notifier.pause()
            #expect(rig.told.count == 1 && notifier.held.isEmpty)
            rig.now(1, .done, "In sight beside the page")
            rig.halves.main.window = KeyWindow()
            notifier.pause()
            rig.halves.main.window = rig.halves.window
            #expect(rig.told.count == 1 && notifier.held.isEmpty)

            rig.now(3, .done, "Cleaned up")
            rig.tells = false   // a question shows, which comes first
            notifier.pause()
            #expect(rig.told.count == 2 && notifier.held.map(\.id) == ["s3"] && notifier.posted.isEmpty)
            rig.tells = true
            rig.bench.showChats()   // back to the chats is a pause too
            #expect(try await waitFor { rig.told.count == 3 })
            #expect(rig.told[2].chats == ["s3"] && !rig.told[2].watched && notifier.held.isEmpty)

            app.sessions[3].status = .done
            notifier.held = [app.sessions[3]]   // held while the user types in the chat
            Notifications.pause(app, watched: true)   // the page beside it ended its film
            #expect(rig.told.count == 3 && notifier.held.count == 1)
        }

        /// What finished and was paused since, as an idle agent is, is news still. What was read on the phone is none.
        @Test func newsIsWhatNobodyRead() throws {
            let rig = try PageRig(stub: true), app = rig.app
            defer { rig.end() }
            for chat in [2, 3] {
                app.sessions[chat - 1].unread = true
                rig.now(chat, .done, "The export works")
            }
            app.sessions[1].status = .paused
            app.sessions[2].unread = false
            rig.notifier.pause()
            #expect(rig.told.map(\.chats) == [["s2"]])
        }

        /// Tabs closed one after another are one pause, whichever way they are closed: the next click would take the
        /// card away.
        @Test func tabsClosedInARowAreOnePause() async throws {
            let rig = try PageRig(.web, stub: true), place = try rig.bench.openBrowser()
            defer { rig.end() }
            place.restore()
            var tabs = PlaceTabs()
            tabs.pages = "abcd".map { .init(id: .init($0), address: "about:blank#\($0)", seen: .now) }
            tabs.front = "a"
            _ = tabs.makeGroup("Reading", with: ["d"])
            place.tabs = tabs
            rig.now(2, .done, "The export works")
            let first = Date()
            place.finish("c")
            place.close("b")   // the menu's way
            #expect(try await waitFor { place.tabs["b"] == nil && place.tabs["c"] == nil } && rig.told.isEmpty)
            #expect(try await waitFor { !rig.told.isEmpty })
            #expect(rig.told.map(\.chats) == [["s2"]] && !rig.told[0].watched && Date().timeIntervalSince(first) >= 1)
            rig.now(3, .done, "Cleaned up")
            place.closeFolder(try #require(place.tabs.groups.first?.id))
            #expect(try await waitFor { rig.told.last?.chats == ["s3"] })
        }

        /// Where the card wouldn't be seen, a notification tells it: over a film that ended, and in another app.
        @Test(arguments: [true, false]) func aPauseOutOfSightIsANotification(film: Bool) throws {
            let rig = try PageRig(stub: true), other = NSWindow()
            defer { rig.end() }
            rig.now(2, .done, "The export works")
            rig.bench.windowInFront = { film ? other : nil }
            if film { Notifications.pause(rig.app, watched: true) } else { rig.notifier.releaseHeld() }
            #expect(rig.told.isEmpty && rig.notifier.held.isEmpty && rig.notifier.posted["s2"] != nil)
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
            rig.now(2, .done, "The export works")
            rig.notifier.pause()
            #expect(app.part { NewsCard(app) }.panel?.parent === rig.halves.window)
            app.part { NewsCard(app) }.close()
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

        /// The card names what finished, first the chat that Look at It shows, and goes with a question.
        @Test func theNewsCardNamesWhatFinished() throws {
            let rig = try PageRig(), app = rig.app, news = app.part { NewsCard(app) }
            defer { rig.end() }
            func words() -> [String] {
                news.panel?.contentView?.allSubviews(of: NSTextField.self).map(\.stringValue) ?? []
            }
            func press(_ title: String) throws {
                let buttons = news.panel?.contentView?.allSubviews(of: NSButton.self) ?? []
                click(try #require(buttons.first { $0.title == title }))
            }
            rig.now(3, .done, "The export works")
            rig.now(4, .error, "No space left")
            rig.now(2, .done, "")
            Notifications.pause(app, watched: true)
            #expect(
                words() == [
                    "While you watched", "Chat 3: The export works", "Chat 4: Failed: No space left",
                    "Chat 2: Ready for review", "Later", "Look at It"
                ])
            #expect(news.panel?.isKeyWindow == false && news.panel?.parent === rig.halves.window)
            try press("Later")
            #expect(news.panel == nil && rig.bench.focusedTab == TabURI.session("s1"))

            rig.now(3, .done, "The export works")
            rig.notifier.pause()
            #expect(words().first == "Meanwhile")
            try press("Look at It")
            #expect(news.panel == nil && rig.bench.focusedTab == TabURI.session("s3") && rig.bench.sight == .both)

            rig.bench.webHasKeys = true
            rig.now(2, .done, "Done")
            rig.notifier.pause()
            #expect(news.panel != nil)
            rig.now(4, .waiting, "Allow npm test?")
            #expect(news.panel == nil && app.part { AnswerHere(app) }.card?.session == "s4")
            #expect(!news.tell([app.sessions[1]], watched: false))   // the question comes first
        }

        @Test func moreThanThreeAreCounted() throws {
            let rig = try PageRig(), news = rig.app.part { NewsCard(rig.app) }
            defer { rig.end() }
            #expect(news.tell(rig.app.sessions, watched: false))
            let words = news.panel?.contentView?.allSubviews(of: NSTextField.self).map(\.stringValue) ?? []
            #expect(words.filter { $0.hasPrefix("Chat") }.count == 3 && words.contains("and 1 more"))
        }

        /// A video that ended is a pause when it was watched with sound for a minute or more: not in a tab that is
        /// muted, or out of sight, where only one floating over the window is watched. A closed tab is a pause too.
        @Test(.timeLimit(minutes: 1)) func aVideosEndAndAClosedTabArePauses() async throws {
            let rig = try PageRig(.web, stub: true), place = try rig.bench.openBrowser()
            defer { rig.end() }
            place.restore()
            let tab = try #require(place.frontPage), page = try #require(place.tabs.front)
            tab.web.loadHTMLString(
                "<title>Film</title><video></video>", baseURL: URL(string: "https://film.example"))
            #expect(try await waitFor { tab.page.title == "Film" && !tab.web.isLoading })
            func ends(after seconds: String, muted: Bool = false, floats: Bool = false) async throws {
                let mode = floats ? "picture-in-picture" : "inline"
                let script = """
                    (() => { const film = document.querySelector('video'); film.muted = \(muted);
                    Object.defineProperty(film, 'webkitPresentationMode', { value: '\(mode)', configurable: true });
                    Object.defineProperty(film, 'duration', { value: \(seconds), configurable: true });
                    film.dispatchEvent(new Event('ended')); })(); 0
                    """
                _ = try await tab.web.evaluateJavaScript(script, in: nil, contentWorld: BrowserTab.world)
            }
            rig.now(2, .done, "The export works")
            for (seconds, muted) in [("20", false), ("NaN", false), ("90", true)] {
                try await ends(after: seconds, muted: muted)
                #expect(rig.told.isEmpty)   // the page's word comes before its answer to the script
            }
            tab.heard.muteChoice = true
            try await ends(after: "90")
            #expect(rig.told.isEmpty)
            tab.heard.muteChoice = nil
            try await ends(after: "90")
            #expect(try await waitFor { !rig.told.isEmpty })
            #expect(rig.told.map(\.chats) == [["s2"]] && rig.told[0].watched)

            place.tabs.open(PlaceTabs.blank)
            #expect(tab.view.window == nil)
            rig.now(3, .done, "Cleaned up")
            try await ends(after: "90")
            #expect(rig.told.count == 1)
            try await ends(after: "90", floats: true)
            #expect(try await waitFor { rig.told.count == 2 } && rig.told[1].watched)
            rig.now(4, .done, "Sorted")
            place.finish(page)
            #expect(try await waitFor { rig.told.count == 3 } && rig.told[2].chats == ["s4"] && !rig.told[2].watched)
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
