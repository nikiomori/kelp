import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

/// Talking to Agents Overview: what is typed on the page, the keys on its stage, the chat beside it, and the row that
/// says how it's doing.

private let overview = "overview:"

/// What a change of the page starts comes on the next turn of the main queue (`track`), and may start one more.
@MainActor private func settle() async {
    for _ in 0..<3 { await withCheckedContinuation { turned in DispatchQueue.main.async { turned.resume() } } }
}

@MainActor private final class Talk {
    let app: AppModel, main: MainWindowController
    var wb: Workbench { app.workbench }

    init(talk: String = "everywhere") {
        _ = testHome
        app = AppModel(builtins: Builtins.all)
        app.settings.apply([SettingKeys.overviewTalk.key: .string(talk)])
        app.extensions.reload()
        app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-ot-atlas")]
        app.worktrees = [Worktree(id: "a", repoId: "r1", branch: "main", path: "/tmp/kelp-ot-atlas")]
        main = MainWindowController(app: app)
        main.window?.setFrameAutosaveName("")
        main.window?.setContentSize(NSSize(width: 1440, height: 900))
        wb.show(workspace: "a")
    }

    func chat(
        _ status: AgentStatus, id: String = "ov", unread: Bool = false, agent: String = Session.claudeAgent,
        asks: String = ""
    ) {
        var chat = Session(id: id, worktreeId: nil, cwd: "/tmp", command: agent, agent: agent, title: "Overview")
        chat.summary = asks
        chat.role = .overview
        chat.status = status
        chat.unread = unread
        app.upsert(chat)
    }
    var tab: OverviewTab? { main.editors.page as? OverviewTab }
    var rows: [String] { main.sidebar.roots.map(\.key) }
}

extension OneAtATime {
    /// Its row is there however it can be talked to, open or not; the field only where it can be talked to here.
    @Test(arguments: [("off", false), ("phone", false), ("everywhere", true)])
    func overviewHasARowAndWhileItCanBeTalkedToHereAField(talk: String, field: Bool) async throws {
        let t = Talk(talk: talk)
        #expect(try await waitFor(3) { t.rows == ["s:" + overview, "p:r1"] })
        t.wb.open(overview)
        let tab = try #require(t.tab)
        #expect(tab.pane == nil)
        #expect(
            try await waitFor(3) {
                t.main.window?.contentView?.layoutSubtreeIfNeeded()
                return (tab.field.window != nil) == field
            })
        #expect(!t.wb.closes(screen: overview))
        t.wb.close(screen: overview)
        #expect(t.wb.page == nil)
        #expect(try await waitFor(3) { t.rows.first == "s:" + overview })
    }

    /// The row's menu takes it out of the sidebar, its page with it. Hidden, it comes with the open page, whose menu
    /// keeps it again, and while its chat needs the user.
    @Test func overviewsRowHidesAndComesBack() async throws {
        let t = Talk(talk: "off")
        defer { t.app.settings.set(SettingKeys.overviewRow, nil) }
        func pick(_ title: String) async throws {
            #expect(try await waitFor(3) { t.rows.first == "s:" + overview })
            t.main.window?.contentView?.layoutSubtreeIfNeeded()
            let menu = try rowMenu(t.main.sidebar, t.main.sidebar.outline, row: 0)
            let item = try #require(menu.items.first { $0.title == title }, "\(menu.items.map(\.title))")
            try #require(item.representedObject as? ClosureTarget).fire()
        }
        t.wb.open(overview)
        try await pick("Hide Agents Overview")
        #expect(t.wb.page == nil && t.wb.closes(screen: overview))
        #expect(try await waitFor(3) { t.rows == ["p:r1"] })
        t.chat(.waiting)
        #expect(try await waitFor(3) { t.rows.first == "s:" + overview })
        t.chat(.idle)
        #expect(try await waitFor(3) { t.rows == ["p:r1"] })
        t.wb.open(overview)
        try await pick("Keep in Sidebar")
        t.wb.close(screen: overview)
        #expect(try await waitFor(3) { t.rows.first == "s:" + overview })
    }

    /// The page offers the talking while it is off, until it's turned on or the offer is put away.
    @Test func thePageOffersToTalkUntilPutAway() {
        let app = BareApp().app
        app.settings.apply([SettingKeys.overviewTalk.key: "off"])
        #expect(OverviewOffer.shows(app))
        app.settings.apply([SettingKeys.overviewTalk.key: "phone"])
        #expect(!OverviewOffer.shows(app))
        app.settings.apply([SettingKeys.overviewTalk.key: "off", SettingKeys.overviewOffer.key: false])
        #expect(!OverviewOffer.shows(app))
    }

    /// The day is a step in from the question: Esc goes back to it. ↩ gives the question's main answer while the page
    /// has the keyboard, and in the field it doesn't.
    @Test func theStageHearsEscAndReturn() async throws {
        let talk = Talk(), was = StripCard.choose
        defer { StripCard.choose = was }
        var given: [SessionChoose] = []
        StripCard.choose = { _, choose in
            given.append(choose)
            return true
        }
        var chat = Session(id: "q", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude", title: "Tests")
        (chat.status, chat.summary) = (.waiting, "Allow Bash: npm test")
        talk.app.upsert(chat)
        talk.wb.open(overview)
        let tab = try #require(talk.tab), window = try #require(talk.main.window)
        func press(_ key: String, _ code: UInt16, held: Bool = false) throws {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: held, keyCode: code)))
        }
        tab.focus()
        #expect(try await waitFor(3) { window.firstResponder is OverviewPageHost && tab.place.chosen == "q" })
        tab.place.show(.today)
        #expect(try await waitFor(3) { tab.view.allSubviews(of: CapsuleSegments.self).first != nil })
        try press("\u{1b}", 53)
        #expect(tab.place.page == .desk)
        #expect(try await waitFor(3) { tab.view.allSubviews(of: CapsuleSegments.self).isEmpty })

        // In the field the key is the field's, and one held down was for something before. Neither answers, once the
        // question has stood long enough to answer either.
        let back = Date()
        #expect(
            try await waitFor(5) {
                tab.field.focus()
                guard tab.field.isTyping else { return false }
                try press("\r", 36)
                window.makeFirstResponder(tab.view.subviews.first)
                try press("\r", 36, held: true)
                return Date() > back + StripCard.arming * 2
            })
        await settle()
        #expect(given.isEmpty)
        try press("\r", 36)
        #expect(try await waitFor(3) { given.map(\.answer) == ["allow"] })

        // The next question comes up under the same key, which was still for the one before.
        let came = Date()
        chat.id = "next"
        talk.app.upsert(chat)
        #expect(
            try await waitFor(3) {
                window.contentView?.layoutSubtreeIfNeeded()
                return tab.place.chosen == "next"
            })
        await settle()
        try press("\r", 36)
        let early = Date() < came + StripCard.arming   // not on a Mac too busy to draw it in time
        await settle()
        #expect(!early || given.count == 1)
        #expect(
            try await waitFor(5) {
                try press("\r", 36)
                return given.count == 2
            })
        #expect(given.last?.id == "next")
    }

    /// A plan takes the stage once it is whole, but not from someone in the field of its goal's page, with words there
    /// or not yet: their next letters are for that field.
    @Test func aPlanWaitsForWhoeverIsInItsField() async throws {
        let talk = Talk()
        talk.wb.open(overview)
        let tab = try #require(talk.tab), window = try #require(talk.main.window)
        var goal = TaskTree(repoId: "r1", words: "A dial")
        goal.asked = Date()
        talk.app.land(TreesEvent(trees: [goal]))
        tab.place.show(.goal(goal.id))
        func field() -> NSTextField? {
            window.contentView?.layoutSubtreeIfNeeded()
            return tab.view.allSubviews(of: NSTextField.self).first { $0.placeholderString == "Anything to add?" }
        }
        #expect(try await waitFor(3) { field() != nil })
        #expect(
            try await waitFor(3) {
                window.makeFirstResponder(field())
                return tab.place.isTyping
            })
        func plan(_ id: String) throws {
            try goal.add(.init(id: id, title: id, words: "Draw it.", done: "It shows."))
            goal.changed = Date() + 1
            talk.app.land(TreesEvent(trees: [goal]))
        }
        try plan("dial")
        #expect(try await waitFor(3) { OverviewNeed.all(talk.app).map(\.id) == [goal.id] })
        await settle()
        #expect(tab.place.page == .goal(goal.id) && tab.place.isTyping)
        window.makeFirstResponder(nil)
        #expect(try await waitFor(3) { !tab.place.isTyping })
        try plan("night")
        #expect(try await waitFor(3) { tab.place.page == .desk && tab.place.chosen == goal.id })
    }

    /// In a narrow page the lists come after the stage and are drawn anew with it. Someone typing under "What needs
    /// doing?" goes on where they were as another question comes up, and ↩ stays theirs.
    @Test(arguments: [900, 1440] as [CGFloat])
    func typingGoesOnAsTheStageChanges(width: CGFloat) async throws {
        let talk = Talk()
        talk.main.window?.setContentSize(NSSize(width: width, height: 900))
        func asks(_ id: String, _ status: AgentStatus) {
            var chat = Session(id: id, worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude", title: id)
            (chat.status, chat.summary) = (status, "Allow npm test?")
            talk.app.upsert(chat)
        }
        asks("one", .waiting)
        asks("two", .waiting)
        talk.wb.open(overview)
        let tab = try #require(talk.tab), window = try #require(talk.main.window)
        func shown(_ id: String) async throws -> Bool {
            try await waitFor(3) {
                window.contentView?.layoutSubtreeIfNeeded()
                return tab.place.chosen == id && tab.field.window != nil
            }
        }
        #expect(try await waitFor(3) { tab.place.chosen != nil })
        let first = try #require(tab.place.chosen), next = first == "one" ? "two" : "one"
        #expect(try await shown(first))
        tab.field.focus()
        func type(_ words: String) throws {
            let editor = try #require(window.firstResponder as? NSTextView)
            editor.insertText(words, replacementRange: editor.selectedRange())
        }
        try type("Show the wi")
        asks(first, .working)
        #expect(try await shown(next))
        await settle()   // whatever would take the keyboard has done so
        #expect(tab.field.isTyping)
        try type("nd")
        #expect(tab.field.text == "Show the wind")
    }

    /// Why a pull request can't be merged is on its page, so that is where ↩ goes. It never ends the following.
    @Test func returnOpensAPullRequestThatCannotBeMerged() async throws {
        let talk = Talk()
        var chat = Session(id: "pr", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude", title: "Badges")
        chat.status = .done
        chat.follow = PRFollow(number: 7, title: "Badges", url: "u", base: "main", project: "Atlas")
        chat.follow?.state = .review
        talk.app.upsert(chat)
        talk.wb.open(overview)
        let tab = try #require(talk.tab), window = try #require(talk.main.window)
        tab.focus()
        #expect(try await waitFor(3) { tab.place.chosen == "pr" })
        window.contentView?.layoutSubtreeIfNeeded()
        func pressReturn() throws {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: "\r",
                        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        }
        // Until the question has stood long enough the key does nothing.
        #expect(
            try await waitFor(5) {
                try pressReturn()
                return talk.wb.tabURIs.contains(TabURI.pullRequest(repo: "r1", number: 7))
            })
    }

    /// The page's menu marks where it can be talked to and changes it; who answers and the notes come with it on.
    @Test func thePagesMenuTurnsTheTalkingOnAndOff() throws {
        let app = BareApp().app
        app.settings.apply([SettingKeys.overviewTalk.key: "off"])
        defer { app.settings.set(SettingKeys.overviewTalk, nil) }
        func on() -> [String] { OverviewMenu.make(app).items.filter { $0.state == .on }.map(\.title) }
        func titles() -> [String] { OverviewMenu.make(app).items.map(\.title) }
        #expect(on() == ["Off"] && !titles().contains("Answered by") && titles().last == "Settings…")
        let everywhere = try #require(OverviewMenu.make(app).items.first { $0.title == "Everywhere" })
        try #require(everywhere.representedObject as? ClosureTarget).fire()
        #expect(app.settings[SettingKeys.overviewTalk] == "everywhere" && OverviewTab.talksHere(app))
        #expect(on().first == "Everywhere")
        #expect(titles().contains("Answered by") && titles().contains("What It Should Know…"))
    }

    /// The chat open beside the page goes once another agent is picked to answer, unless it is at something.
    @Test(arguments: [(AgentStatus.idle, false), (.working, true), (.waiting, true)])
    func anotherAgentPickedClosesTheOldOnesChat(old: AgentStatus, stays: Bool) async throws {
        let t = Talk()
        defer { t.app.settings.set(SettingKeys.overviewAgent, nil) }
        t.wb.open(overview)
        let tab = try #require(t.tab)
        #expect(!OverviewMenu.make(t.app).items.contains { $0.title == "Terminal" })
        t.chat(old)
        t.wb.chatBeside = "ov"
        #expect(try await waitFor(3) { tab.pane != nil })
        t.app.settings.set(SettingKeys.overviewAgent, "grok")
        #expect(try await waitFor(3) { (tab.pane != nil) == stays })
        await settle()
        #expect((tab.pane != nil) == stays)
    }

    /// The plan's use in the menu is its week's, or its month's for a plan counted by the month.
    @Test(
        arguments: [
            (["session", "week"], "23 % of the week"), (["month"], "23 % of the month"), (["session"], nil), ([], nil)
        ] as [([String], String?)])
    func theMenuSaysWhatIsUsed(kinds: [String], says: String?) {
        let plan = kinds.map { UsageView.Line(label: "", used: $0 == "session" ? 0.9 : 0.23, kind: $0) }
        #expect(OverviewMenu.used(plan) == says)
    }

    /// The chat stays closed whatever it does: what it asks is on the stage, and counts on its row. It opens where
    /// what's typed would answer its question, and the words stay.
    @Test func theChatAsksOnThePageAndOpensOnlyWhenAsked() async throws {
        let t = Talk()
        t.wb.open(overview)
        let tab = try #require(t.tab)
        func count() -> String? {
            (t.main.sidebar.outline.view(atColumn: 0, row: 0, makeIfNecessary: true) as? SidebarCell)?.trailing
                .stringValue
        }
        #expect(try await waitFor(3) { t.rows.first == "s:" + overview && count() == "" })
        t.chat(.waiting, asks: "Which branch?")
        #expect(try await waitFor(3) { tab.place.chosen == "ov" && count() == "1" })
        #expect(tab.pane == nil && t.wb.chatBeside == nil)
        tab.field.text = "and the docs?"
        tab.ask(tab.field.text)
        #expect(try await waitFor(3) { tab.pane != nil })
        #expect(tab.field.text == "and the docs?")
        let pane = try #require(tab.pane?.session.pane)
        pane.onClose?(pane)
        #expect(tab.pane == nil && t.wb.chatBeside == nil)
        t.chat(.idle)
        #expect(try await waitFor(3) { count() == "" })
    }

    /// Its pane switches between the chat and the terminal, with the words while there is room for them, and what it
    /// asks about a merge shows once: in the chat, or over the terminal.
    @Test func overviewsPaneSwitchesToTheChatView() async throws {
        let t = Talk()
        t.chat(.waiting, asks: "Allow merging webshop #8 Order emails → main (squash, no checks)?")
        t.wb.focus(session: "ov")
        #expect(try await waitFor(3) { t.tab?.pane != nil })
        let beside = try #require(t.tab?.pane), pane = beside.session.pane
        let control = try #require(beside.session.control)
        #expect(control.wide.isDescendant(of: beside) && control.narrow.isDescendant(of: beside))
        #expect(pane.chat == nil && pane.overviewCard?.isHidden == false)
        pane.chooseChat(true)
        #expect(pane.chat?.model.asks == .permission && pane.overviewCard?.isHidden == true)
        #expect(pane.chat?.model.canGoBack == false)   // no Fork and no Undo Turn under its answers
        pane.chooseChat(false)
        #expect(pane.chat == nil && pane.overviewCard?.isHidden == false)
        for (width, small) in [(400.0, false), (280, true), (400, false)] {
            beside.frame.size.width = width
            beside.needsLayout = true
            beside.layoutSubtreeIfNeeded()
            #expect(control.wide.isHidden == small && control.narrow.isHidden != small, "\(width)")
        }
        // Closed and opened again, it is in the view it was left in, and asks there.
        pane.chooseChat(true)
        t.wb.chatBeside = nil
        #expect(try await waitFor(3) { t.tab?.pane == nil })
        t.wb.chatBeside = "ov"
        #expect(try await waitFor(3) { t.tab?.pane?.session.pane.chat != nil })
        #expect(t.tab?.pane?.session.pane.overviewCard?.isHidden == true)
    }

    /// An agent whose conversations Kelp doesn't draw has its terminal alone, and no switch.
    @Test func overviewsPaneHasNoSwitchWithoutAChatView() async throws {
        let t = Talk()
        t.chat(.waiting, agent: "amp")
        t.wb.focus(session: "ov")
        #expect(try await waitFor(3) { t.tab?.pane != nil })
        #expect(t.tab?.pane?.session.control == nil)
    }

    /// Every way to a chat (a notification, ⇧⌘U, a link) shows Overview's on its own screen, never in a project's tab.
    @Test func goingToOverviewsChatShowsItsScreen() async throws {
        let t = Talk()
        t.chat(.waiting)
        #expect(AttentionQueue(t.app).sessions.map(\.id) == ["ov"])
        t.wb.focus(session: "ov")
        #expect(t.wb.page == overview && t.wb.chatBeside == "ov")
        #expect(try await waitFor(3) { t.tab?.pane?.session.sessionId == "ov" })
        #expect(t.wb.layouts["a"].allTabs.isEmpty)
    }

    /// Its row is orange while it asks, and in full ink once it doesn't.
    @Test func overviewsRowTurnsOrangeWhenItAsks() async throws {
        let t = Talk()
        #expect(try await waitFor(3) { t.rows.first == "s:" + overview })
        // Looked up each time, because the sidebar may draw its rows anew.
        func cell() -> SidebarCell? {
            t.main.sidebar.outline.view(atColumn: 0, row: 0, makeIfNecessary: true) as? SidebarCell
        }
        t.chat(.waiting)
        #expect(try await waitFor(3) { cell()?.nameInk == SidebarInk.asks })
        t.chat(.done)
        #expect(try await waitFor(3) { cell().map { $0.nameInk == $0.ink(.full) } == true })
    }

    /// The page is about the agents at work, so the chat that talks about them isn't one of its rows.
    @Test func overviewsOwnChatIsNoRow() {
        let app = BareApp().app
        var chat = Session(id: "ov", cwd: "/tmp", command: "claude", agent: "claude", status: .working)
        chat.role = .overview
        app.sessions = [chat]
        let model = OverviewModel(app: app)
        #expect(model.cards.isEmpty && model.project(of: "ov") == nil)
    }
}
