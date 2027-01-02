import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinBots
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The user's OpenBot bots in the window: their faces, their chats and jobs, and what "@" does with them.

private let ada = Bot(
    id: "ada", name: "Ada", title: "Code reviewer", color: "#3b82f6", routines: [.init(id: "r1", name: "Standup")])
private let juno = Bot(id: "juno", name: "Juno")

private func chat(
    _ id: String, _ bot: Bot, _ status: AgentStatus = .idle, summary: String = "", parent: String? = nil,
    in workspace: String? = nil
) -> Session {
    var chat = Session(
        id: id, worktreeId: workspace, cwd: "/", command: "/bin/cat", agent: bot.agent, status: status,
        title: bot.name)
    (chat.summary, chat.parent) = (summary, parent)
    chat.unread = status != .idle
    return chat
}
@MainActor private func rig(_ chats: [Session] = [], open: Bool = true) -> BareApp {
    let rig = BareApp()
    rig.app.land(BotsEvent(bots: [ada, juno], open: open))
    rig.app.sessions = chats
    return rig
}
/// The buttons of the foot's line, laid out as wide as the sidebar.
@MainActor private func faces(_ app: AppModel) -> [BotFace] {
    let line = BotFaces(app: app)
    line.frame.size = NSSize(width: 240, height: 40)
    line.layoutSubtreeIfNeeded()
    return line.subviews.compactMap { $0 as? BotFace }
}

@Suite(.serialized) @MainActor struct OpenBotTests {
    @Test func aBotHasItsNameAndFaceButIsNoAgentToStart() {
        let app = rig([chat("a", ada)]).app
        #expect(app.catalog.name(ada.agent) == "Ada" && app.catalog.color(ada.agent) == ada.color)
        #expect(app.catalog.icon(ada.agent) === app.catalog.icon(ada.agent) && app.catalog.icon(ada.agent) != nil)
        #expect(!app.catalog.all.contains { $0.id == ada.agent })
        #expect(app.catalog.name(Bot(id: "gone", name: "").agent) == "OpenBot")
    }

    /// The faces follow the bots' own chats, not the jobs agents gave them, and say the rest under the pointer.
    @Test func theFacesSayWhatTheBotsDo() {
        let app = rig([
            chat("a", ada, .working), chat("j", juno, .waiting, summary: "Allow running npm publish?"),
            chat("job", ada, .error, parent: "a", in: "w")
        ]).app
        #expect(faces(app).map(\.bot) == [ada, juno])
        #expect(faces(app).map(\.toolTip) == ["Ada: Working", "Juno asks: Allow running npm publish?"])
        #expect(faces(app).allSatisfy { !$0.clipsToBounds })   // the mark stands past the face's corner
        #expect(!SidebarCell.anyWorking(app.sessions, app))   // a bot's chat isn't in Chats, whose bubble that fills
        app.sessions = [chat("a", ada, .done)]
        #expect(faces(app).map(\.toolTip) == ["Ada: Done", "Juno"])
    }

    @Test func aHiddenBotComesBackFromTheMenu() throws {
        let app = rig().app
        defer { app.settings.set(SettingKeys.hiddenBots, []) }
        func menu() -> [String] { Bots.menu(ada, app).items.filter { !$0.isSeparatorItem }.map(\.title) }
        #expect(menu() == ["Open", "Open in OpenBot", "Run Routine", "Hide Ada"])
        app.settings.set(SettingKeys.hiddenBots, ["juno"])
        #expect(faces(app).map(\.bot) == [ada] && menu().last == "Show Hidden Bots")
        #expect(!Bots.menu(juno, app).items.contains { $0.title == "Run Routine" })
    }

    /// The rest of the bots are a right-click away once the first is in.
    @Test func moreBotsConnectFromAFace() {
        let app = rig().app
        func offers() -> Bool { Bots.menu(ada, app).items.contains { $0.title == "Connect More Bots…" } }
        #expect(!offers())
        app.land(BotsEvent(bots: [ada], open: true, others: [juno]))
        #expect(offers() && app.catalog.name(juno.agent) == "Juno")   // its face stands in the window
    }

    @Test(arguments: [(240.0, 1), (100, 2), (40, 6)]) func facesThatDontFitGoOnUnder(width: Double, lines: Int) {
        let size = NSSize(width: 16, height: 16)
        let (places, height) = BotFaces.places(Array(repeating: size, count: 6), in: width)
        #expect(Set(places.map(\.y)).count == lines && places.first?.x == 2 * Metrics.gapWide)
        #expect(height == CGFloat(lines) * (16 + Metrics.gapWide) + Metrics.gapWide)
        #expect(BotFaces.places([], in: width).height == 0)
    }

    /// What a bot asks is counted, answered here and shown on the strip, though its chat is in no workspace.
    @Test func aBotThatAsksIsInTheQueueAndOnTheStrip() {
        let app = rig([chat("j", juno, .waiting, summary: "Allow running npm publish?")]).app
        #expect(Session.needingYou(app).map(\.id) == ["j"])
        let items = AgentStrip.state(app, putOff: []).items
        #expect(items.map(\.name) == ["Juno"] && items.map(\.cell) == [.asks] && items.map(\.session) == ["j"])
    }

    /// Closing a bot's tab stops nothing, so it isn't asked about; its own chat stays, and has no such items.
    @Test func closingABotsChatOnlyClosesItsTab() async {
        let app = rig([chat("a", ada, .working), chat("job", ada, .working, parent: "x", in: "w")]).app
        #expect(app.sessions.allSatisfy { $0.isMidTurn && !$0.stopsWhenClosed })
        #expect(await SessionTab.close(app, session: "a"))
        #expect(app.session("a") != nil && app.onHold.isEmpty)
        let menu = NSMenu()
        AgentActions(app).addSessionItems(to: menu, "a") {}
        #expect(menu.items.filter { !$0.isSeparatorItem }.suffix(2).map(\.title) == ["Open in OpenBot", "Copy Link"])
    }
}

extension OpenBotTests {
    /// There is no terminal under a bot's chat, nothing to stop it with or change its model, and no going back.
    @Test func aBotsChatHasOnlyWhatItCanDo() async {
        let app = rig([chat("a", ada, .working), chat("job", ada, parent: "x", in: "w")], open: false).app
        let own = ChatModel(id: "a", app: app), job = ChatModel(id: "job", app: app)
        #expect(ChatViews(app: app).isChat(chat("a", ada)) && own.isBot && own.botSleeps)
        #expect(!own.canGoBack && !own.canTune)
        #expect(await own.commands().map(\.title) == ["/clear"])
        #expect(await own.commands(anywhere: true).isEmpty)
        #expect(await job.commands().isEmpty)   // it would clear the user's own talk with the bot
        app.land(BotsEvent(bots: [ada], open: true))
        #expect(!own.botSleeps)
    }

    /// "@" lists the bots first, by the start of their names.
    @Test(arguments: [
        ("", ["Ada", "Juno", "f"]), ("a", ["Ada", "f"]), ("JU", ["Juno", "f"]), ("una", ["f"])
    ]) func theListAfterAtStartsWithTheBots(query: String, shown: [String]) {
        let rig = rig()
        rig.app.sessions = [
            Session(id: "me", worktreeId: rig.workspace.id, cwd: rig.repo, command: "x", agent: "claude")
        ]
        let model = ChatModel(id: "me", app: rig.app)
        let file = ChatPick.Row(title: "f", note: "", insert: "f ", section: .files)
        #expect(
            ChatPick.mentions(bots: model.botsToMention(), files: [file], chats: [], project: [], query)
                .map(\.title) == shown)
        rig.app.sessions = [chat("a", ada)]
        #expect(ChatModel(id: "a", app: rig.app).botsToMention().isEmpty)   // a bot gives no jobs from here
    }

    /// A bot's name, picked or typed, tells the agent how to give it the job; "@Adam" and "mail@Ada" don't.
    @Test(arguments: [
        ("Ask @Ada, please", true), ("@Ada", true), ("Ask @Adam", false), ("mail@Ada", false), ("Ada", false)
    ]) func aNamedBotGetsTheJob(text: String, named: Bool) async throws {
        let rig = rig()
        rig.app.sessions = [
            Session(id: "me", worktreeId: rig.workspace.id, cwd: rig.repo, command: "x", agent: "claude")
        ]
        let sent = try #require(await ChatModel(id: "me", app: rig.app).written(ChatDraft(text: text)))
        #expect(sent.hasPrefix(text) && sent.contains("kelp session new --agent openbot:ada") == named)
    }

    /// A message OpenBot didn't take is held over the field, not shown as sent too, and the chat says why.
    @Test func aMessageThatWasntTakenSaysWhy() {
        let app = rig([chat("a", ada)]).app, model = ChatModel(id: "a", app: app)
        model.sending = ["one more"]
        #expect(model.sent == ["one more"] && !model.neverSent)
        app.sessions[0].status = .error
        app.sessions[0].summary = "Not sent: 30 requests in the last hour."
        app.sessions[0].next = ["one more"]
        #expect(model.sent.isEmpty && model.neverSent)
        #expect(model.stopped == "Not sent: 30 requests in the last hour.")
    }

    /// A draft that names a bot keeps it.
    @Test func aDraftKeepsItsBot() {
        let app = rig([chat("a", ada)]).app
        let draft = ChatDraft(text: "@Juno hi", extras: [ChatExtra(word: "@Juno", bot: "juno")])
        draft.keep("a", in: app)
        #expect(ChatDraft.kept("a", in: app) == draft)
    }

    /// A bot may see no file here: its rows carry the file's text, where an agent's carry the path.
    @Test func aFileForABotIsItsText() {
        func row(_ agent: String) -> ChatPick.Row? {
            ChatPick.files(["Sources/App.swift"], [.init("Sources/App.swift")], "app", to: agent).first
        }
        #expect(row(ada.agent)?.extra == ChatExtra(word: "@Sources/App.swift", kind: .file))
        #expect(row("claude")?.extra == nil)
    }
}
