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

/// Talking to Agents Overview: the field at the top of the page, the chat beside it, and the row that says how it's doing.

private let overview = "overview:"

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
        #expect(OverviewTab.showsField(t.app) == field && tab.pane == nil)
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

    /// Today opened from the line on Now is a step in: Esc steps back, and the field has the keyboard again. Picked with
    /// the switch it is a page of its own, which Esc leaves alone.
    @Test func escGoesBackFromTheDaysListToNow() async throws {
        let talk = Talk()
        talk.wb.open(overview)
        let tab = try #require(talk.tab), window = try #require(talk.main.window)
        func escape() throws {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber,
                        context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false,
                        keyCode: 53)))
        }
        func typesInField() -> Bool {
            (window.firstResponder as? NSView)?.isDescendant(of: tab.field) == true
        }
        #expect(!tab.place.back())
        tab.place.openToday()
        #expect(try await waitFor(3) { window.firstResponder is OverviewPageHost })
        try escape()
        #expect(tab.place.page == .now && !tab.place.fromNow)
        #expect(try await waitFor(3) { typesInField() })
        tab.place.show(.today)
        #expect(try await waitFor(3) { !typesInField() })
        window.makeFirstResponder(tab.view.subviews.first)
        try escape()
        #expect(tab.place.page == .today)
    }

    /// Who takes the words, and the arrow, stay at the box's right edge while they are sent and once they're refused.
    @Test func theLineKeepsItsWidthWhileSending() async throws {
        let talk = Talk()
        talk.wb.open(overview)
        let field = try #require(talk.tab?.field)
        try #require(try await waitFor(5) { field.bounds.width > 400 })
        let arrow = try #require(field.allSubviews(of: IconButton.self).first)
        let right = arrow.convert(arrow.bounds, to: field).maxX
        field.text = "stop it"
        for sending in [true, false] {
            field.sending = sending
            talk.main.window?.layoutIfNeeded()
            #expect(abs(arrow.convert(arrow.bounds, to: field).maxX - right) < 1, "sending: \(sending)")
        }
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
        #expect(app.settings[SettingKeys.overviewTalk] == "everywhere" && OverviewTab.showsField(app))
        #expect(on().first == "Everywhere")
        #expect(titles().contains("Answered by") && titles().contains("What It Should Know…"))
    }

    /// The name in the field is a menu of who answers, with what each plan has used. The one picked is named there, and
    /// the other one's chat goes from beside the page, unless it is at something.
    @Test(arguments: [(AgentStatus.idle, false), (.working, true), (.waiting, true)])
    func theFieldNamesWhoAnswersAndChangesIt(old: AgentStatus, stays: Bool) async throws {
        let t = Talk()
        defer { t.app.settings.set(SettingKeys.overviewAgent, nil) }
        t.wb.open(overview)
        let tab = try #require(t.tab)
        #expect(try await waitFor(3) { tab.field.who.words == "Claude Code" })
        let menu = OverviewMenu.answers(t.app)
        #expect(menu.items.first?.title == "Answered by" && menu.items.last?.title == "What It Should Know…")
        #expect(!menu.items.contains { $0.title == "Terminal" })
        t.chat(old)
        t.wb.chatBeside = "ov"
        #expect(try await waitFor(3) { tab.pane != nil })
        t.app.settings.set(SettingKeys.overviewAgent, "grok")
        #expect(try await waitFor(3) { tab.field.who.words == "Grok" })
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

    /// A chat begun on a phone opens on the Mac with its screen, at work or not, and closing it leaves the page alone.
    @Test func aChatBegunOnAPhoneOpensWithTheScreen() async throws {
        let t = Talk(talk: "phone")
        t.chat(.working)
        t.wb.open(overview)
        let tab = try #require(t.tab)
        tab.focus()
        #expect(try await waitFor(3) { tab.pane?.session.sessionId == "ov" })
        let pane = try #require(tab.pane?.session.pane)
        pane.onClose?(pane)
        #expect(tab.pane == nil && t.wb.chatBeside == nil && !OverviewTab.showsField(t.app))
    }

    /// The chat opens by itself once when it asks, and closed it stays closed while it asks the same.
    @Test func theChatOpensBesideThePageWhenItAsksAndCanBeClosed() async throws {
        let t = Talk()
        t.wb.open(overview)
        let tab = try #require(t.tab)
        t.chat(.working)
        #expect(tab.pane == nil && OverviewTab.showsField(t.app))
        t.chat(.waiting)
        #expect(try await waitFor(3) { tab.pane != nil && !OverviewTab.showsField(t.app) })
        t.wb.chatBeside = nil
        #expect(try await waitFor(3) { tab.pane == nil && OverviewTab.showsField(t.app) })
        var heard = false
        track {
            t.wb.overviewChat?.unread == true
        } changed: {
            heard = $0
        }
        t.chat(.waiting, unread: true)
        #expect(try await waitFor(3) { heard })
        #expect(tab.pane == nil)
        // What's typed now would answer its question, so the chat opens and the words stay.
        tab.field.text = "and the docs?"
        tab.send(tab.field.text)
        #expect(try await waitFor(3) { tab.pane != nil })
        #expect(tab.field.text == "and the docs?")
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
        t.chat(.waiting, agent: "cursor")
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
