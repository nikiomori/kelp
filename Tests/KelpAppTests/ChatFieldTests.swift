import Agents
import AppKit
import Core
import SwiftUI
import TestSupport
import Testing
import os

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

// What the chat view's message field takes: commands and files from its lists, tiles, the last message again, and the
// words left in it.

@Test(
    arguments: [
        ("/", 1, ChatPick.Kind.command, "", 0), ("/comp", 5, .command, "comp", 0), ("/comp", 3, .command, "co", 0),
        ("/team/re", 8, .command, "team/re", 0), ("Now /ti", 7, .skill, "ti", 4), ("Use $ti", 7, .skill, "$ti", 4),
        ("see @Sou", 8, .file, "Sou", 4), ("a\n@b/c", 6, .file, "b/c", 2), ("@", 1, .file, "", 0),
        ("Fix #21", 7, .item, "21", 4), ("#", 1, .item, "", 0)
    ] as [(String, Int, ChatPick.Kind, String, Int)])
func theWordAtTheCaretOpensAList(text: String, caret: Int, kind: ChatPick.Kind, query: String, start: Int) {
    let range = NSRange(location: start, length: caret - start)
    #expect(ChatPick.at(caret, in: text) == ChatPick(kind: kind, query: query, range: range))
}

@Test(arguments: [
    ("", 0), ("In /Users/me", 12), ("me@home", 7), ("/comp now", 9), ("@a ", 3), ("@a", 9), ("C#", 2), ("5$", 2),
    ("# Title", 7)
])
func otherWordsOpenNone(text: String, caret: Int) { #expect(ChatPick.at(caret, in: text) == nil) }

@Test(arguments: [
    ("co", ["/compact-all", "/compact", "/context", "/ponytail:compare"]),
    ("compact", ["/compact", "/compact-all"]), ("TEXT", ["/context"]), ("zz", []),
    ("", ["/ponytail:compare", "/compact-all", "/compact", "/context", "/notify", "/team/tidy", "$tidy"]),
    // "/team/" is a folder's commands and "/Users/me" none. "$" is a part of Codex's names, which "/" finds too.
    ("team/", ["/team/tidy"]), ("Users/me", []), ("ti", ["$tidy", "/team/tidy", "/notify"]), ("$ti", ["$tidy"])
])
func theNearestCommandComesFirst(query: String, found: [String]) {
    let all = ["/ponytail:compare", "/compact-all", "/compact", "/context", "/notify", "/team/tidy", "$tidy"].map {
        ChatPick.Row(title: $0, note: "", insert: $0 + " ")
    }
    #expect(ChatPick.commands(all, query).map(\.title) == found)
}

/// An agent that doesn't say its commands offers those of its own that work in the chat, and after them the user's. Of
/// two with one name, the one that runs is there: OpenCode, Kilo and Qwen Code let the user's take the place of theirs.
@Test(
    arguments: [
        ("antigravity", "compact", false), ("codex", "review", false), ("copilot", "plan", false),
        ("crush", "init", false), ("cursor", "commit", false), ("droid", "compress", false), ("grok", "goal", false),
        ("kilo", "review", true), ("omp", "commit", false), ("opencode", "init", true), ("pi", "compact", false),
        ("qwen", "commit", true)
    ])
func anAgentsCommandsAreListedOnce(agent: String, both: String, isUsers: Bool) {
    let users = [SessionOffers.Command(name: both, about: "Mine"), .init(name: "ship", about: "Mine")]
    let all = AgentCommands.all(of: agent, with: users), own = AgentCommands.known(to: agent)
    #expect(all.count == own.count + 1 && Set(all.map(\.name)).count == all.count)
    #expect(all.last?.name == "ship" && all.first { $0.name == both }.map { $0.about == "Mine" } == isUsers)
    #expect(!own.contains { $0.about.isEmpty })
}

@Test func theBestFileComesFirst() {
    let paths = ["docs/changes.md", "Sources/Chat/ChatFoot.swift", "Sources/My Files/chat.txt"]
    let rows = ChatPick.files(paths, paths.map(ProjectFiles.FuzzyPath.init), "chat.txt", to: "claude")
    let best = ChatPick.Row(
        title: "chat.txt", note: "Sources/My Files", insert: "@\"Sources/My Files/chat.txt\" ", section: .files)
    #expect(rows.first == best)
    let plain = ChatPick.files(paths, paths.map(ProjectFiles.FuzzyPath.init), "chatfoot", to: "codex")
    #expect(plain.map(\.insert) == ["Sources/Chat/ChatFoot.swift "])
}

@Test(arguments: [
    (" Look ", ["/a/b.png"], "claude", "@/a/b.png Look"), ("Look", ["/a/my b.png"], "claude", "@\"/a/my b.png\" Look"),
    ("Look", ["/a/b.png", "/c.txt"], "codex", "/a/b.png /c.txt Look"), ("", ["/a/b.png"], "claude", "@/a/b.png"),
    ("/review", ["/c.txt"], "claude", "/review @/c.txt"), ("Hi", [], "claude", "Hi"),
    // Pictures the agent can get come first, named as a terminal names a file. One not there is a path.
    ("Look", ["/c.txt", "/tmp/kelp-1/b c.png"], "claude", #"/tmp/kelp-1/b\ c.png @/c.txt Look"#),
    ("/Users/me is full", ["/tmp/kelp-1/b.JPG"], "codex", "/tmp/kelp-1/b.JPG /Users/me is full"),
    ("/review", ["/tmp/kelp-1/b.png"], "claude", "/review @/tmp/kelp-1/b.png")
])
func filesGoWithTheWords(text: String, files: [String], agent: String, message: String) {
    #expect(ChatDraft(text: text, files: files).message(to: agent) == message)
}

/// A message taken back is in the field as it was, with its pictures as tiles.
@Test func aMessageTakenBackHasItsPicturesAgain() {
    let draft = ChatDraft(text: "Look at\nthis", files: ["/tmp/kelp-1/b c.png", "/tmp/kelp-1/a.gif"])
    #expect(["claude", "codex"].allSatisfy { ChatDraft(sent: draft.message(to: $0)) == draft })
}

@Test func upBringsBackWhatWasSent() {
    var history = ChatHistory()
    let sent = ["one", "two"]
    #expect(history.step(1, field: "", sent: sent) == "two")
    #expect(history.step(1, field: "two", sent: sent) == "one")
    #expect(history.step(1, field: "one", sent: sent) == nil)   // the first one
    #expect(history.step(-1, field: "one", sent: sent) == "two")
    #expect(history.step(1, field: "two!", sent: sent) == nil)   // changed: the arrows are the field's
    #expect(history.step(-1, field: "two", sent: sent) == "")
    #expect(history.step(-1, field: "", sent: sent) == nil)
    #expect(history.step(1, field: "", sent: sent) == "two")   // from the last one again
    #expect(history.step(1, field: "", sent: []) == nil)
    var alone = ChatHistory()   // the last one a picture without words
    #expect(["", "two"] == [1, 1].map { alone.step($0, field: "", sent: ["two", ""]) })
}

@MainActor private func session(_ id: String, _ agent: String = "claude", cwd: String = "/p") -> Session {
    Session(id: id, worktreeId: "w", cwd: cwd, command: agent, agent: agent, status: .idle)
}

/// Kept while the tests run: a view holds its window weakly.
@MainActor private var shownWindows: [NSWindow] = []

extension OneAtATime {
    /// The commands one chat was told are there at once for the next one in its folder, not for one elsewhere.
    @Test func commandsKnownInAFolderAreThereAtOnce() async {
        let app = BareApp().app
        app.sessions = [session("a"), session("b", cwd: "/q")]
        let known = SessionOffers.Offers(commands: [.init(name: "compact", about: "", skill: false)])
        app.part { ChatOffers() }.byPlace[["claude", "/p", ""]] = known
        #expect(await ChatModel(id: "a", app: app).offers() == known)
        #expect(await ChatModel(id: "b", app: app).offers() == .init())
    }

    /// Stopped before its first word, the agent takes the message back: it is in the field again with its file, before
    /// what was typed since, and no longer shown as sent.
    @Test func aMessageStoppedOverIsInTheFieldAgain() async throws {
        let rig = try await AppRig(files: [:]), agent = FieldAgent(), handle = ChatField.Handle()
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("agents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(
            AgentManifest(
                id: "asker", name: "Asker", command: "/bin/bash", args: agent.args, env: agent.env, givesBack: .taken)
        ).write(to: folder.appendingPathComponent("asker.json"))
        let chat = try await rig.client.call(SessionCreate(cwd: rig.repo, agent: "asker"))
        rig.app.sessions = [chat]
        let model = ChatModel(id: chat.id, app: rig.app), window = field(model, handle)
        shownWindows.append(window)
        let text = try #require(window.firstResponder as? NSTextView)
        func type(_ words: String) { text.insertText(words, replacementRange: NSRange(location: 0, length: 0)) }
        type("Fix the queue")
        model.draft.files = ["/tmp/queue.txt"]
        handle.send()
        #expect(try await waitFor(20) { agent.lines == ["/tmp/queue.txt Fix the queue"] && model.working })
        #expect(model.sent == agent.lines && text.string.isEmpty && model.draft.isEmpty)
        type("and its name")
        text.doCommand(by: #selector(NSResponder.cancelOperation(_:)))   // ⎋
        #expect(try await waitFor { text.string == "Fix the queue\nand its name" })
        #expect(model.draft == ChatDraft(text: text.string, files: ["/tmp/queue.txt"]) && model.sent.isEmpty)
    }

    /// What a plan is to be about is a message: the chat shows it at once, as it was typed, without the command.
    @Test func thePlansWordsAreShownAtOnce() async throws {
        let rig = try await AppRig(files: [:]), agent = FieldAgent()
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("agents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(
            AgentManifest(id: "grok", name: "Grok", command: "/bin/bash", args: agent.args, env: agent.env)
        ).write(to: folder.appendingPathComponent("grok.json"))
        rig.app.sessions = [try await rig.client.call(SessionCreate(cwd: rig.repo, agent: "grok"))]
        let model = ChatModel(id: rig.app.sessions[0].id, app: rig.app)
        #expect(await model.send("/plan Keep the order") && model.sent == ["Keep the order"])
        #expect(try await waitFor(20) { agent.lines == ["/plan Keep the order"] })
        #expect(model.message(of: "/plan") == nil && model.message(of: "/compact it") == nil)
    }

    /// What the agent is given to hear now is counted once it is taken, for the chat to go to its end (`Given`). Words
    /// put in its field aren't, nor is a message that waits for the turn's end.
    @Test func whatIsGivenNowIsCounted() async throws {
        let rig = try await AppRig(files: [:]), app = rig.app
        defer { rig.done() }
        let id = try await rig.client.call(SessionCreate(cwd: rig.repo, command: "/bin/cat")).id
        #expect(await app.call(SessionSend(id: id, text: "Go on")) != nil && app.given.times == [id: 1])
        #expect(await app.call(SessionSend(id: id, text: "Go", enter: false)) != nil && app.given.times == [id: 1])
        #expect(await app.call(SessionNext(id: id, add: "Later")) == true && app.given.times == [id: 1])
        let review = CommentSend(id: rig.workspace.id, session: id, text: "Look")   // a terminal takes none
        #expect(await app.tryCall(review).error != nil && app.given.times == [id: 1])
    }

    /// ↑ brings back a message with its pictures, and ↓ takes them away again. The user's own file stays.
    @Test func upBringsBackAMessageWithItsPictures() async throws {
        let model = ChatModel(id: "a", app: BareApp().app), window = field(model, ChatField.Handle())
        shownWindows.append(window)
        let text = try #require(window.firstResponder as? NSTextView)
        let sent = ["/tmp/kelp-1/a.png Look", "/tmp/kelp-1/b.png", "Go on"].enumerated().map {
            SessionConversation.Turn(id: "\($0)", role: .user, text: $1)
        }
        model.show(.init(turns: sent, more: false, known: true))
        model.draft.files = ["/tmp/notes.txt"]
        let steps = [
            (true, "Go on", []), (true, "", ["/tmp/kelp-1/b.png"]), (true, "Look", ["/tmp/kelp-1/a.png"]),
            (false, "", ["/tmp/kelp-1/b.png"]), (false, "Go on", []), (false, "", [])
        ]
        for (up, words, pictures) in steps {
            text.doCommand(by: up ? #selector(NSResponder.moveUp(_:)) : #selector(NSResponder.moveDown(_:)))
            #expect(
                try await waitFor { text.string == words && model.draft.files == ["/tmp/notes.txt"] + pictures })
        }
    }

    /// What isn't sent stays with its chat, and goes with it.
    @Test func unsentWordsStayWithTheirChat() {
        let app = BareApp().app
        app.sessions = [session("a"), session("b")]
        let model = ChatModel(id: "a", app: app)
        model.draft = ChatDraft(text: "Half a", files: ["/on/the/host.png"])
        model.keepDraft()
        #expect(ChatModel(id: "a", app: app).draft == model.draft && ChatModel(id: "b", app: app).draft.isEmpty)
        app.sessions.removeFirst()
        ChatDraft(text: "b").keep("b", in: app)
        #expect(app.uiState[ChatDraft.key]?["a"] == nil)
        ChatDraft().keep("b", in: app)
        #expect(app.uiState[ChatDraft.key] == nil)
    }

    /// Each menu marks what the chat runs with, and the efforts are its own model's.
    @Test func theMenusMarkWhatTheChatRunsWith() {
        let model = ChatModel(id: "a", app: BareApp().app)
        let offers = SessionOffers.Offers(
            models: [
                .init(id: "opus", name: "Opus 5.6", efforts: ["low", "xhigh"]),
                .init(id: "haiku", name: "Haiku 5.5", efforts: ["low", "high"])
            ], modes: [.manual, .plan])
        let line = ChatSetupLine(
            model: model, setup: ChatSetup(model: "claude-haiku-5-5", effort: "high", mode: .plan))
        func said(_ rows: [ChoiceMenu.Row]) -> [String] { rows.map { $0.title + ($0.now ? " Now" : "") } }
        #expect(said(line.models(offers)) == ["Opus 5.6", "Haiku 5.5 Now"])
        #expect(said(line.efforts(offers)) == ["Low", "High Now"])
        #expect(said(line.modes(offers)) == ["Manual mode", "Plan mode Now"])
        #expect(line.models(.init()).isEmpty && line.efforts(.init()).isEmpty)
    }

    /// Another agent's menus have its own words and models, marked though its file leaves the provider out. They say a
    /// choice at once, and take the next one before the chat is opened again, which goes with it.
    @Test func anotherAgentsMenusAreItsOwn() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [session("a", "copilot")]
        let offers = SessionOffers.Offers(
            models: [.init(id: "x/gpt-6", name: "x/gpt-6", efforts: ["off", "high"])], modes: [.manual, .auto])
        let line = ChatSetupLine(model: model, setup: ChatSetup(model: "gpt-6", effort: "off", mode: .auto))
        #expect(line.models(offers).map(\.now) == [true])
        #expect(line.efforts(offers).map(\.title) == ["Off", "High"])
        #expect(line.modes(offers).map(\.title) == ["Interactive", "Autopilot"])

        model.show(.init(turns: [], more: false, known: true, setup: ChatSetup(model: "gpt-6", mode: .manual)))
        line.modes(offers)[1].act()
        #expect(model.setup == ChatSetup(model: "gpt-6", mode: .auto) && model.canChoose)
        line.efforts(offers)[1].act()
        #expect(model.reopening == "Reopening this chat with High, Autopilot…")
        // Its next agent says nothing yet as it starts.
        model.show(.init(turns: [], more: false, known: true))
        #expect(model.setup == ChatSetup(model: "gpt-6", effort: "high", mode: .auto))
        var was = ChatSetup(model: "a", effort: "low", mode: .plan, context: .init(used: 1, window: 2))
        model.changing = .init(to: ChatChoice(model: "b", effort: nil), from: was, pid: nil)
        was.model = "b"
        #expect(model.setup == was)
    }

    /// OpenCode and Kilo take a change as they run (`ChatSetup.takes`), and say what they run with by the names in their
    /// terminal. A new model keeps the effort if it has it too. What Kelp's plugin lists is read each time.
    @Test func anAgentThatTakesAChangeHasItsOwnMenus() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [session("a", "opencode")]
        func runs(_ setup: ChatSetup, takes: Bool = true) {
            var setup = setup
            setup.takes = takes ? true : nil
            model.changing = nil
            model.show(.init(turns: [], more: false, known: true, setup: setup))
        }
        let offers = SessionOffers.Offers(
            models: [
                .init(id: "x/alpha", name: "Alpha", efforts: ["default", "low", "high"]),
                .init(id: "x/beta", name: "Beta", efforts: ["default", "high"]),
                .init(id: "x/gamma", name: "Gamma", efforts: [])
            ], modes: [.manual, .plan])
        app.part { ChatOffers() }.byPlace[model.place] = offers
        runs(ChatSetup(model: "Alpha", mode: .plan), takes: false)
        #expect(!model.canTune)
        #expect(await model.offers() == offers)
        runs(ChatSetup(model: "Alpha", mode: .plan))
        #expect(model.canChoose)
        #expect(await model.offers() == .init())   // Kelp's service is away

        var line: ChatSetupLine { ChatSetupLine(model: model, setup: model.setup ?? ChatSetup()) }
        func said(_ rows: [ChoiceMenu.Row]) -> [String] { rows.map { $0.title + ($0.now ? " Now" : "") } }
        #expect(said(line.modes(offers)) == ["Build", "Plan Now"])
        #expect(said(line.efforts(offers)) == ["Default Now", "Low", "High"])
        line.efforts(offers)[2].act()
        #expect(model.setup == ChatSetup(model: "Alpha", effort: "high", mode: .plan) && model.reopening == nil)
        line.models(offers)[1].act()
        #expect(model.setup == ChatSetup(model: "Beta", effort: "high", mode: .plan))
        line.models(offers)[2].act()
        #expect(model.setup == ChatSetup(model: "Gamma", mode: .plan) && line.efforts(offers).isEmpty)
        var own = ChatSetup(model: "Alpha")
        own.modeName = "My Reviewer"
        runs(own)
        line.models(offers)[1].act()
        #expect(model.setup?.modeName == "My Reviewer" && said(line.modes(offers)) == ["Build", "Plan"])
    }

    /// Kilo takes it with the next message, which is said while it works. A chat that sleeps takes it as it wakes.
    @Test(
        arguments: [
            (.working, "Your next message goes with Beta, Plan."),
            (.waiting, "Your next message goes with Beta, Plan."),
            (.done, nil), (.paused, nil)
        ] as [(AgentStatus, String?)])
    func aChoiceComesWithTheNextMessage(status: AgentStatus, says: String?) {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [session("a", "kilo")]
        app.sessions[0].status = status
        var setup = ChatSetup(model: "Alpha", effort: "high", mode: .manual)
        (setup.takes, setup.next) = (true, ChatChoice(model: "Beta", effort: "default", mode: .plan))
        model.show(.init(turns: [], more: false, known: true, setup: setup))
        #expect(model.setup == ChatSetup(model: "Beta", mode: .plan))
        #expect(model.reopening == says && model.canChoose)
    }

    /// The line says what is on its way till the agent is up with it, whichever call waits for that: one start takes
    /// all that is chosen, and the other call is answered sooner. When the agent refuses it, what was chosen since
    /// still comes.
    @Test(arguments: [true, false]) func theLineSaysWhatStillComes(starts: Bool) async throws {
        let path = tmp().path + "/kelp-tune-\(getpid()).sock", server = try Unix.listen(path)
        defer {
            close(server)
            unlink(path)
        }
        let waits = starts ? "model" : "effort", up = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
        Thread.detachNewThread {   // until the app's client hangs up (the test's end)
            let fd = accept(server, nil, nil)
            defer { close(fd) }
            var lines = LineBuffer(), buf = [UInt8](repeating: 0, count: 65536)
            while case let n = read(fd, &buf, buf.count), n > 0 {
                for line in lines.append(Data(buf[0..<n])) {
                    guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                        let id = m["id"] as? Int, let asked = m["params"] as? [String: Any]
                    else { continue }
                    @Sendable func answer(_ result: String) {
                        _ = Unix.writeAll(fd, Data((#"{"jsonrpc":"2.0","id":\#(id),"result":\#(result)}"# + "\n").utf8))
                    }
                    if m["method"] as? String != SessionTune.name {
                        answer("null")
                    } else if asked[waits] != nil {
                        up.withLock { $0 = { answer("true") } }
                    } else {
                        answer("\(starts)")
                    }
                }
            }
        }
        let app = BareApp().app, model = ChatModel(id: "a", app: app), client = try RPCClient(socket: path)
        defer { client.close() }
        app.daemon.use(client)
        app.sessions = [session("a", "codex")]
        model.tune(SessionTune(id: "a", model: "b"))
        let first = model.lastChange
        model.tune(SessionTune(id: "a", effort: "high"))
        #expect(model.reopening == "Reopening this chat with b, High…")
        app.sessions[0].status = .working
        #expect(model.reopening == "After this turn, the chat reopens with b, High.")
        app.sessions[0].pid = 7   // its next agent, which goes on with a message that waited
        #expect(model.reopening == "Reopening this chat with b, High…")

        #expect(try await waitFor(30) { up.withLock { $0 != nil } })
        if starts {
            for _ in 0..<3 { _ = await app.quiet(SessionConversation(id: "a")) }   // what the other call does is over
            await mainActorTurns()
            #expect(model.reopening == "Reopening this chat with b, High…")
        } else {
            app.sessions[0].status = .done
            app.sessions[0].chosen = ChatChoice(model: nil, effort: "high")
            await first?.value
            #expect(model.reopening == "Reopening this chat with High…")
            app.sessions[0].chosen = nil
        }
        up.withLock(\.self)?()
        #expect(try await waitFor(30) { model.reopening == nil })
    }

    /// What is chosen while such an agent works or asks is said to come after the turn, and shows till it did. A paused
    /// chat says nothing: it wakes with it.
    @Test(
        arguments: [
            (.working, "After this turn, the chat reopens with gpt-6-luna, High, Approve for me."),
            (.done, "Reopening this chat with gpt-6-luna, High, Approve for me…"), (.paused, nil)
        ] as [(AgentStatus, String?)])
    func aChoiceComesAfterTheTurn(status: AgentStatus, says: String?) {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [session("a", "codex")]
        app.sessions[0].status = status
        app.sessions[0].chosen = ChatChoice(model: "gpt-6-luna", effort: "high", mode: .auto)
        #expect(model.setup == ChatSetup(model: "gpt-6-luna", effort: "high", mode: .auto))   // it has no file yet
        #expect(model.reopening == says && model.canChoose)
        app.sessions[0].chosen = nil
        #expect(model.reopening == nil && model.setup == nil)
    }

    /// A chat that isn't opened again says why, also while its session still names the choice. An agent that didn't
    /// start has the last word. Only a service that is replaced says nothing then: the next one opens the chat.
    @Test(
        arguments: [
            (.notStarted("error: no such model"), "It is back as it was.\nerror: no such model"),
            (.halfTyped(""), "The chat wasn’t reopened: the agent’s terminal has text you didn’t send."),
            (.stillRuns(""), "The chat wasn’t reopened: something the agent started still runs, and would end."),
            (.invalidParams("Not changed"), "Not changed"), (.connectionClosed, nil), (.updating, nil)
        ] as [(RPCError, String?)])
    func aChatThatIsNotReopenedSaysWhy(error: RPCError, says: String?) {
        #expect(ChatModel.why(error, "It is back as it was.", due: true) == says)
        #expect(ChatModel.why(error, "It is back as it was.", due: false) == says ?? error.message)
    }

    /// Only an agent on this Mac that Kelp knows how to change has menus.
    @Test func onlyAnAgentHereCanBeChanged() {
        let app = BareApp().app
        app.sessions = [session("a"), session("b", "codex"), session("c"), session("d", "kilo")]
        app.sessions[2].tmux = "main"
        let can = ["a", "b", "c", "d", "none"].map { ChatModel(id: $0, app: app).canTune }
        #expect(can == [true, true, false, false, false])
    }

    /// What the project has for its agents stands after an agent's own, as it is now, and works in the chat. A skill is
    /// listed in the middle of a message too, for the agents that take one there: Codex by its "$", which "/" finds.
    @Test func whatTheProjectHasIsListed() async throws {
        let rig = try await AppRig(files: [:]), home = tmp().path
        defer { rig.done() }
        func add(_ path: String, _ data: Data) throws {
            let file = rig.root.appendingPathComponent(path)
            try Paths.ensure(file.deletingLastPathComponent())
            try data.write(to: file)
        }
        for id in ["codex", "copilot", "grok", "opencode"] {
            let agent = AgentManifest(id: id, name: id, command: "/bin/sleep", args: ["60"], env: ["HOME": home])
            try add("agents/\(id).json", JSONEncoder().encode(agent))
        }
        func model(_ agent: String) async throws -> ChatModel {
            let chat = try await rig.client.call(SessionCreate(cwd: rig.repo, agent: agent))
            rig.app.sessions.append(chat)
            return ChatModel(id: chat.id, app: rig.app)
        }
        let copilot = try await model("copilot"), ship = ChatPick.Row(title: "/ship", note: "Ship $1", insert: "/ship ")
        try add("repo/.claude/commands/ship.md", Data("Ship $1".utf8))
        #expect(await copilot.commands().last == ship && copilot.hint(after: "/ship ") == "[arguments]")
        let read = Task { await copilot.commands() }
        read.cancel()   // as the next letter does
        _ = await read.value
        #expect(copilot.hint(after: "/ship ") == "[arguments]")
        try add("repo/.agents/skills/tidy/SKILL.md", Data("---\ndescription: Tidies\n---\n".utf8))
        let tidy = ChatPick.Row(title: "/tidy", note: "Skill · Tidies", insert: "/tidy ", runs: true)
        #expect(await copilot.commands().suffix(2) == [ship, tidy])

        var shown = false
        copilot.showTerminal = { shown = true }
        await copilot.followCommand("/ship", after: nil, wait: .seconds(0.05))
        #expect(!shown)
        await copilot.followCommand("/shop", after: nil, wait: .seconds(0.05))
        #expect(shown)

        let codex = try await model("codex"), grok = try await model("grok")
        #expect(await copilot.commands(anywhere: true) == [tidy])
        #expect(await grok.commands(anywhere: true).isEmpty)
        for typed in ["Now $ti", "Now /i"] {   // and not /init
            let handle = ChatField.Handle(), window = field(codex, handle)
            shownWindows.append(window)
            let text = try #require(window.firstResponder as? NSTextView)
            text.string = ""
            text.insertText(typed, replacementRange: NSRange(location: 0, length: 0))
            #expect(try await waitFor(5) { handle.list?.rows.map(\.title) == ["$tidy"] })
            text.doCommand(by: #selector(NSResponder.insertTab(_:)))
            #expect(text.string == "Now $tidy " && codex.sent.isEmpty)
        }

        // A draft kept since before the app began: its command stands in a folder, which nothing has read yet.
        try add("repo/.opencode/command/team/review.md", Data("Review".utf8))
        let kept = ChatDraft(text: "/team/review it", files: ["/c.txt"])
        #expect(try await model("opencode").written(kept) == "/team/review it /c.txt")
    }

    /// ↩ takes the row that is lit. Without one the words go as they are typed: a command of the agent's own that Kelp
    /// doesn't list, a path, a price. ⇥ takes the first row all the same.
    @Test(
        arguments: [
            ("copilot", "/deploy", nil, "/deploy", "/deploy "),
            ("copilot", "/dep", nil, "/deploy-all", "/deploy-all "),
            ("copilot", "/tasks", nil, "/tasks", "/kelp-tasks "), ("copilot", "/", "/", nil, "/compact "),
            ("copilot", "/mcp", nil, "/mcp", "/mcp-builder "),
            ("copilot", "/mcp-", nil, "/mcp-builder", "/mcp-builder "),
            ("copilot", "Put it in /docs", nil, "Put it in /docs", "Put it in /docs-writer "),
            ("codex", "/kelp", nil, "$kelp-tasks", "$kelp-tasks "), ("codex", "/tasks", nil, "/tasks", "$kelp-tasks "),
            ("codex", "It costs 5 $", nil, "It costs 5 $", "It costs 5 $docs-writer "),
            ("codex", "Ask $docs", "Ask $docs-writer ", nil, "Ask $docs-writer ")
        ] as [(String, String, String?, String?, String)])
    func returnTakesOnlyTheRowThatIsLit(
        agent: String, typed: String, field: String?, sent: String?, tab: String
    ) async throws {
        for (key, field, sent) in [
            (#selector(NSResponder.insertNewline(_:)), field, sent), (#selector(NSResponder.insertTab(_:)), tab, nil)
        ] {
            let (model, handle, text) = try fieldWithCommands(agent)
            text.insertText(typed, replacementRange: NSRange(location: 0, length: 0))
            #expect(try await waitFor(5) { handle.list?.isOpen == true })
            text.doCommand(by: key)
            if let field { #expect(text.string == field && model.lastSent == nil) }
            if let sent { #expect(try await waitFor(5) { model.lastSent?.text == sent }) }
        }
    }

    /// The list is read again for each letter, and ↩ may come before that is done: it takes no row of the word before.
    @Test func aQuickReturnTakesNoOlderRow() async throws {
        let (model, handle, text) = try fieldWithCommands("copilot")
        text.insertText("/dep", replacementRange: NSRange(location: 0, length: 0))
        #expect(try await waitFor(5) { handle.list?.rows.first?.title == "/deploy-all" })
        text.insertText("loy", replacementRange: NSRange(location: 4, length: 0))
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(try await waitFor(5) { model.lastSent?.text == "/deploy" })
    }

    /// A command that ↑ brings back opens no list, which would take the next ↑.
    @Test func goingBackPassesACommand() throws {
        let (model, handle, text) = try fieldWithCommands("copilot")
        let sent = ["First", "/deploy", "Last"]
        model.show(
            .init(turns: sent.map { .init(id: $0, role: .user, text: $0, at: .now) }, more: false, known: true))
        for words in sent.reversed() {
            text.doCommand(by: #selector(NSResponder.moveUp(_:)))
            #expect(text.string == words && handle.list?.pick == nil)
        }
    }

    /// A command in a folder looks like a path, and is one the agent has: what can follow it stands after it in grey,
    /// and files go behind it, as it runs only at the start.
    @Test func aCommandInAFolderIsNoPath() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [session("a", "opencode")]
        app.part { ChatOffers() }.own[model.place] = [.init(name: "team/review", about: "", hint: "[branch]")]
        #expect(model.hint(after: "/team/review ") == "[branch]" && model.hint(after: "/team/ship ").isEmpty)
        let command = await model.written(ChatDraft(text: "/team/review it", files: ["/c.txt"]))
        let path = await model.written(ChatDraft(text: "/Users/me is full", files: ["/c.txt"]))
        #expect(command == "/team/review it /c.txt" && path == "/c.txt /Users/me is full")
    }

    /// Keys in the field while a list is open are the list's. After a "/" alone nothing in it is lit: ↓ goes to its
    /// first row, and ↩ takes the third, which waits for words.
    @Test func aRowOfTheListGoesInTheField() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("a", "codex")]
        let window = field(model, handle)
        let text = try #require(window.firstResponder as? NSTextView)
        text.insertText("/", replacementRange: NSRange(location: 0, length: 0))
        #expect(try await waitFor(5) { handle.list?.isOpen == true })
        for _ in 0..<3 { text.doCommand(by: #selector(NSResponder.moveDown(_:))) }
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.string == "/plan " && model.draft.text == "/plan " && handle.list?.isOpen == false)
        #expect(model.hint(after: text.string) == "[prompt]")
        // ⎋ closes the list and leaves the words, until another word is typed.
        text.string = ""
        text.insertText("/", replacementRange: NSRange(location: 0, length: 0))
        #expect(try await waitFor(5) { handle.list?.isOpen == true })
        text.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        text.insertText("i", replacementRange: NSRange(location: 1, length: 0))
        #expect(text.string == "/i" && handle.list?.isOpen == false)
    }

    /// ↩ on a command that needs nothing after it does it; ⇥ only completes it, and one that takes words waits for them
    /// with what they are in grey.
    @Test func aCommandRunsOrWaitsForItsWords() async throws {
        let (app, model, handle, text) = claudeField()
        func take(_ typed: String, _ key: Selector) async throws {
            text.string = ""
            text.insertText(typed, replacementRange: NSRange(location: 0, length: 0))
            #expect(try await waitFor(5) { handle.list?.rows.first?.title.hasPrefix(typed) == true })
            text.doCommand(by: key)
        }
        try await take("/ren", #selector(NSResponder.insertNewline(_:)))
        #expect(text.string == "/rename " && model.hint(after: text.string) == "[name]")
        #expect(texts(text).contains("[name]"))
        text.insertText("x", replacementRange: NSRange(location: 8, length: 0))
        #expect(!texts(text).contains("[name]"))
        try await take("/mod", #selector(NSResponder.insertTab(_:)))
        #expect(text.string == "/model " && model.menu == nil)
        try await take("/mod", #selector(NSResponder.insertNewline(_:)))
        #expect(text.string.isEmpty && model.draft.isEmpty && model.sent.isEmpty)
        #expect(model.menu == .model)
        #expect(try await waitFor(5) { model.menu == nil })   // the line under the field took it, and opens it
        #expect(await model.commands().map(\.note).prefix(4) == ["About", "About", "About", "Opens in Terminal"])
        app.sessions[0].status = .working   // its menu is there while it works too
        #expect(await model.commands().first { $0.title == "/model" }?.note == "About")
        #expect(await model.commands(anywhere: true).isEmpty)
    }

    /// A command that doesn't exist stays in the field with the one it was near, till it's changed or ↩ comes again.
    @Test func aSlipIsCaughtOnce() async throws {
        let (_, model, _, text) = claudeField()
        text.insertText("/modle", replacementRange: NSRange(location: 0, length: 0))
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.string == "/modle" && model.misspelt == .init(text: "/modle", name: "modle", meant: "model"))
        text.insertText("s", replacementRange: NSRange(location: 6, length: 0))
        #expect(model.misspelt == nil)
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(model.misspelt?.name == "modles")
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.string.isEmpty && model.misspelt == nil)   // on its way
        #expect(!model.catches("/context") && !model.catches("/Users/modle") && !model.catches("modle"))
    }

    /// /model and /effort choose for this chat, by a menu or by what follows them.
    @Test func theModelIsChosenHere() {
        let (app, model, _, _) = claudeField()
        #expect(model.answersHere("/effort") && model.menu == .effort)
        #expect(model.answersHere("/model nonsense") && model.menu == .model)
        model.menu = nil
        #expect(model.answersHere("/model Opus 5.6") && model.menu == nil && model.tuning)
        #expect(!model.answersHere("/context"))
        // While it works too: sent on, it would change every new chat.
        app.sessions[0].status = .working
        #expect(model.answersHere("/model") && model.menu == .model)
        app.sessions[0].agent = "codex"   // opened again with a change, once its turn is over
        #expect(model.answersHere("/model") && model.canChoose)
    }

    /// A command with a screen of its own shows the terminal at once, and one nothing comes of does after a while. One
    /// that prints, starts a turn or empties the page leaves the chat where it is, also when it printed before the
    /// app began to follow it.
    @Test(arguments: [
        ("mcp", false, false, 60.0, true), ("context", true, false, 0.05, false), ("init", false, true, 0.05, false),
        ("clear", false, false, 0.05, false), ("context", false, false, 0.05, true)
    ])
    func onlyAScreenShowsTheTerminal(name: String, prints: Bool, works: Bool, wait: Double, shows: Bool) async {
        let (app, model, _, _) = claudeField()
        var shown = false
        model.showTerminal = { shown = true }
        if works { app.sessions[0].status = .working }
        let last = model.turns.last?.id
        if prints {
            model.show(.init(turns: [.init(id: "p", role: .user, text: "/context")], more: false, known: true))
        }
        await model.followCommand("/" + name, after: last, wait: .seconds(wait))
        #expect(shown == shows)
    }

    /// One the chat offers leaves no line there, as setting Codex's plan mode, and has no screen either. Qwen Code's
    /// /init asks before it replaces a QWEN.md. One that needs words opens a menu without them, which shows at once,
    /// whatever else the agent does.
    @Test(arguments: [
        ("codex", "plan", false, false), ("codex", "status", false, true), ("qwen", "compress", false, false),
        ("qwen", "init", false, true), ("grok", "plan", false, false), ("codex", "review", true, true),
        ("codex", "review the last commit", false, false), ("opencode", "goal", false, true),
        ("opencode", "users goal", false, false), ("kilo", "users goal", false, false),
        ("codex", "users goal", false, true)
    ])
    func aCommandOfferedInTheChatStaysThere(agent: String, name: String, works: Bool, shows: Bool) async {
        let (app, model, _, _) = claudeField()
        app.sessions[0].agent = agent
        // The user has a "goal" too, which runs in place of some agents' own.
        let isUsers = name == "users goal", name = isUsers ? "goal" : name
        if isUsers { app.part { ChatOffers() }.own[model.place] = [.init(name: name, about: "Mine")] }
        if works { app.sessions[0].status = .working }
        var shown = false
        model.showTerminal = { shown = true }
        await model.followCommand("/" + name, after: model.turns.last?.id, wait: .seconds(0.05))
        #expect(shown == shows)
    }

    /// A message being typed keeps its field: the rest of it would go to the terminal.
    @Test func theTerminalDoesntComeUnderWhatIsTyped() async {
        let (_, model, _, _) = claudeField()
        var shown = false
        model.showTerminal = { shown = true }
        model.draft.text = "Look at the"
        await model.followCommand("/context", after: model.turns.last?.id, wait: .seconds(0.05))
        #expect(!shown)
    }

    /// The field of a chat with `agent`, for which the user keeps two commands and three skills.
    private func fieldWithCommands(_ agent: String) throws -> (ChatModel, ChatField.Handle, NSTextView) {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("a", agent)]
        let sign = agent == "codex" ? "$" : ""
        app.part { ChatOffers() }.own[model.place] =
            ["deploy-all", "deploy"].map { .init(name: $0, about: "") }
            + ["docs-writer", "kelp-tasks", "mcp-builder"].map {
                .init(name: sign + $0, about: "", skill: true, anywhere: true)
            }
        let window = field(model, handle)
        shownWindows.append(window)
        return (model, handle, try #require(window.firstResponder as? NSTextView))
    }

    private func claudeField() -> (AppModel, ChatModel, ChatField.Handle, NSTextView) {
        let app = BareApp().app
        app.sessions = [session("a")]
        app.part { ChatOffers() }.byPlace[["claude", "/p", ""]] = .init(
            models: [.init(id: "opus", name: "Opus 5.6", efforts: ["low", "high"])],
            commands: [
                .init(name: "model", about: "About", hint: "<model>"), .init(name: "context", about: "About"),
                .init(name: "rename", about: "About", hint: "[name]"), .init(name: "mcp", about: "About")
            ])
        let model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        model.show(.init(turns: [], more: false, known: true, setup: .init(model: "claude-opus-5-6", effort: "high")))
        let window = field(model, handle)
        shownWindows.append(window)
        return (app, model, handle, window.firstResponder as? NSTextView ?? NSTextView())
    }
    /// The labels beside the field's text that show.
    private func texts(_ text: NSTextView) -> [String] {
        var view: NSView? = text
        while let at = view, !(at is StartPrompt) { view = at.superview }
        return view?.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue) ?? []
    }

    /// The list stands over the field, not on it: a row is hit above the words, and the words are still hit.
    @Test func theListStandsOverTheField() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("a", "codex")]
        let window = field(model, handle), view = try #require(window.contentView)
        let text = try #require(window.firstResponder as? NSTextView)
        text.insertText("/", replacementRange: NSRange(location: 0, length: 0))
        #expect(try await waitFor(5) { handle.list?.isOpen == true })
        view.layoutSubtreeIfNeeded()
        let words = text.convert(text.bounds, to: nil)
        let list = try #require(view.allSubviews(of: NSScrollView.self).first { !text.isDescendant(of: $0) })
        #expect(list.convert(list.bounds, to: nil).minY >= words.maxY)
    }

    /// With nothing typed, a number marks the answer that the agent's own menu has it for, and ↩ takes it. With more
    /// behind it, it is the first of a message and answers nothing, so no answer is lit.
    @Test(arguments: [("1", nil), ("2", 0), ("4", 2), ("5", nil)] as [(String, Int?)])
    func aNumberAloneIsItsAnswers(typed: String, answer: Int?) async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var asks = session("a", "grok")
        (asks.status, asks.choices) = (.waiting, ["Yes, proceed", "No, reject", "Never allow: touch", "Always"])
        (asks.summary, asks.choiceKeys, asks.choiceAt) = ("Allow touch?", ["2", "3", "4", ""], 1)
        app.sessions = [asks]
        var answers = 0
        model.showTerminal = { answers += 1 }   // nobody is there to take one
        let window = field(model, ChatField.Handle())
        shownWindows.append(window)
        let text = try #require(window.firstResponder as? NSTextView)
        func press(_ key: Selector) { text.doCommand(by: key) }
        await model.arm(asks.summary)

        text.insertText(typed, replacementRange: NSRange(location: 0, length: 0))
        #expect(text.string == typed && model.chosen == answer ?? 1 && model.returnAnswers == (answer != nil))
        if answer != nil {
            press(#selector(NSResponder.insertNewline(_:)))
            #expect(try await waitFor(5) { answers == 1 })
            #expect(text.string.isEmpty && model.lastSent == nil)
            text.insertText(typed, replacementRange: NSRange(location: 0, length: 0))
        }
        text.insertText(" tries are enough", replacementRange: NSRange(location: 1, length: 0))
        #expect(!model.returnAnswers)   // none is lit
        press(#selector(NSResponder.insertNewline(_:)))
        #expect(try await waitFor(5) { model.lastSent?.text == typed + " tries are enough" })
    }

    /// A number typed before the agent asked is none of its answers, and one typed as the question came waits for ↩ till
    /// that can't have been meant for something else.
    @Test func aNumberFromBeforeAnswersNothing() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [session("a", "codex")]
        let window = field(model, ChatField.Handle())
        shownWindows.append(window)
        let text = try #require(window.firstResponder as? NSTextView)
        text.insertText("1", replacementRange: NSRange(location: 0, length: 0))
        (app.sessions[0].status, app.sessions[0].choices) = (.waiting, ["Yes, proceed", "No"])
        app.sessions[0].summary = "Allow touch?"
        #expect(model.chosen == 0 && !model.isNumber("1"))
        text.string = ""
        text.insertText("2", replacementRange: NSRange(location: 0, length: 0))
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.string == "2" && model.lastSent == nil && model.isNumber("2"))
    }

    /// In a dialog of several questions too. Where several answers can be ticked each number ticks its own.
    @Test func aNumberTicksItsAnswer() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var asks = session("a")
        let options = ["a", "b", "c"].map { SessionQuestion.Option(label: $0, about: "") }
        (asks.status, asks.summary) = (.waiting, "One?")
        asks.questions = [
            SessionQuestion(question: "One?", options: options),
            SessionQuestion(question: "Two?", options: options, several: true)
        ]
        app.sessions = [asks]
        let window = field(model, ChatField.Handle())
        shownWindows.append(window)
        let text = try #require(window.firstResponder as? NSTextView)
        await model.arm(model.card?.question)
        text.insertText("2", replacementRange: NSRange(location: 0, length: 0))
        #expect(text.string == "2" && model.sheet?.isTicked(1) == true && model.sheet?.index == 0)
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(text.string.isEmpty && model.sheet?.index == 1)
        for typed in ["1", "3"] { text.insertText(typed, replacementRange: NSRange(location: 0, length: 0)) }
        #expect(text.string.isEmpty && model.sheet?.answers == ["One?": ["b"], "Two?": ["a", "c"]])
    }

    /// ⌘V asks the pane first, which takes files and pictures.
    @Test func aPasteIsOfferedToThePane() throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [session("a")]
        var asked = 0
        handle.paste = { _ in
            asked += 1
            return true
        }
        let window = field(model, handle)
        let text = try #require(window.firstResponder as? NSTextView)
        text.paste(nil)
        #expect(asked == 1 && text.string.isEmpty && text.acceptableDragTypes.isEmpty)
    }

    private func field(_ model: ChatModel, _ handle: ChatField.Handle) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: ChatFoot(model: model, field: handle))
        view.sizingOptions = []
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        handle.focus()
        return window
    }
}
