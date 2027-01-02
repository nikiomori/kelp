import AgentData
import Agents
import AppKit
import Core
import DesignKit
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit

private typealias Turn = SessionConversation.Turn

/// "u" a message, "#" one with a picture that isn't on record and "i" with one that is, "a" an answer that ended, "d" a
/// run of tools, "/" a command and "p" what it printed. The agent was stopped in the answer "s", in the tools "x" and
/// before anything came of the message "n".
private func turns(_ kinds: String) -> [Turn] {
    kinds.enumerated().map { index, kind in
        let at = Date(timeIntervalSince1970: Double(index) * 10), id = "\(kind)\(index)"
        switch kind {
        case "u": return Turn(id: id, role: .user, text: "Ask \(index)", at: at)
        case "#": return Turn(id: id, role: .user, text: "[Image #1] what is it?", at: at)
        case "i":
            var seen = Turn(id: id, role: .user, text: "[Image #1] what is it?", at: at)
            seen.steps = [.init(tool: "", detail: "", id: id, pictures: 1)]
            return seen
        case "/": return Turn(id: id, role: .user, text: "/context", at: at)
        case "n", "x":
            var stopped = Turn(id: id, role: kind == "n" ? .user : .did, text: "Ask \(index)", at: at)
            stopped.over = false
            return stopped
        case "d": return Turn(id: id, role: .did, text: "Read a file", at: at)
        case "p":
            var printed = Turn(id: id, role: .agent, text: "12%", at: at)
            printed.printed = .plain
            return printed
        default:
            var said = Turn(id: id, role: .agent, text: "Said \(index)", at: at)
            said.ended = at
            if kind == "s" { said.over = false }
            return said
        }
    }
}

/// Which messages show Edit, and what was asked in the turn each comes after, where the copy ends.
@Test(
    arguments: [
        ("ua", false, ["u0": "start"]),
        ("uauda", false, ["u0": "start", "u2": "u0"]),
        ("ua", true, [:]),   // the start isn't read yet
        ("uaudu", false, ["u0": "start", "u2": "u0"]),   // typed while it worked
        ("uudau", false, ["u0": "start", "u4": "u1"]),   // its agent was killed before it did anything
        ("usuau", false, ["u0": "start", "u2": "u0", "u4": "u2"]),   // stopped while it answered
        ("uauxuau", false, ["u0": "start", "u2": "u0", "u4": "u2", "u6": "u4"]),   // stopped at work
        ("uauxau", false, ["u0": "start", "u2": "u0", "u5": "u2"]),   // stopped at work, then woken
        ("uauuxu", false, ["u0": "start", "u2": "u0", "u5": "u2 u3"]),
        ("uannu", false, ["u0": "start", "n2": "u0", "n3": "n2", "u4": "n3"]),   // stopped at once, twice
        ("ua/pu", false, ["u0": "start", "u4": "u0"]),   // a command in between is nothing it was asked
        ("ua#au", false, ["u0": "start", "u4": "#2"]),   // the picture can't be sent again
        ("uaiau", false, ["u0": "start", "i2": "u0", "u4": "i2"]),
        ("/pua", false, ["u2": "start"])
    ] as [(String, Bool, [String: String])])
func theMessagesThatCanBeAskedAnotherWay(kinds: String, more: Bool, places: [String: String]) {
    let turns = turns(kinds), answers = ChatAnswer.all(turns, working: false)
    let found = ChatEdit.places(turns, answers, more: more).mapValues { place in
        guard case .after(let turn) = place else { return "start" }
        return turns.filter { $0.role == .user && $0.at.map(turn.holds) == true }.map(\.id).joined(separator: " ")
    }
    #expect(found == places)
}

/// Edit lies over a message and takes no room, so nothing moves when it can be edited: one just sent is as high.
@MainActor
@Test(arguments: ["Go on", "Go on with every beach on the page, and look at it in both of the themes before you stop."])
func editTakesNoRoom(text: String) {
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app), turn = Turn(id: "u", role: .user, text: text, at: .now)
    func height(_ view: some View) -> CGFloat {
        NSHostingView(rootView: view.frame(width: 400)).fittingSize.height
    }
    let sent = height(PromptBand(text: text, model: model))
    #expect(model.canAskAside && sent > 30)
    for place in [nil, ChatEdit.Place.start] {
        #expect(height(TurnView(turn: turn, model: model, code: .labelColor, place: place)) == sent)
    }
}

/// The message is changed in its own place: what is typed under the conversation stays there, and is what a restart
/// brings back.
@MainActor @Test func editingAMessageLeavesWhatIsTypedAlone() async throws {
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app)
    model.draft = ChatDraft(text: "half a thought")
    let comments = CommentSend.heading + "\n- a.swift:1"
    await model.edit(Turn(id: "u", role: .user, text: "Fix it\n\n" + comments), at: .start)
    let edit = try #require(model.editing)
    #expect(edit.draft.text == "Fix it" && edit.rest == comments && model.draft.text == "half a thought")
    // The words may stand in the picture's path as well.
    await model.edit(Turn(id: "u", role: .user, text: "/tmp/kelp-1/queue.png queue"), at: .start)
    #expect(model.editing?.draft == ChatDraft(text: "queue", files: ["/tmp/kelp-1/queue.png"]))
    #expect(model.editing?.rest == nil)
    let row = ChatPick.Row(
        title: "#7", note: "", insert: "#7 ", section: .issues, symbol: "", extra: ChatExtra(word: "#7", kind: .issue))
    model.mentioned(row, inEdit: true)
    #expect(model.editing?.draft.extras.map(\.word) == ["#7"] && model.draft.extras.isEmpty)
    model.keepDraft()
    #expect(ChatDraft.kept("s", in: app).text == "half a thought")
}

extension OneAtATime {
    /// A message is asked again with its pictures, those its agent has on record as files made of them.
    @Test func aMessageIsAskedAgainWithItsPictures() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("agents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(AgentManifest(id: "claude", name: "Claude", command: "/bin/sleep", args: ["30"]))
            .write(to: folder.appendingPathComponent("claude.json"))
        let chat = try await rig.client.call(SessionCreate(cwd: rig.repo, agent: "claude"))
        rig.app.sessions = [chat]
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let picture = try #require(bitmap?.representation(using: .png, properties: [:]))
        let file = rig.root.appendingPathComponent("chat.jsonl")
        let sent: [[String: Any]] = [
            ["type": "text", "text": "[Image #1] Look"],
            ["type": "image", "source": ["type": "base64", "data": picture.base64EncodedString()]]
        ]
        try JSONSerialization.data(withJSONObject: [
            "type": "user", "timestamp": "2026-12-28T09:00:00.000Z", "message": ["role": "user", "content": sent]
        ]).write(to: file)
        _ = try await rig.client.call(SessionHook(id: chat.id, event: "working", transcript: file.path))
        let model = ChatModel(id: chat.id, app: rig.app)
        let turn = try #require(try await rig.client.call(SessionConversation(id: chat.id))?.turns.first)
        await model.edit(turn, at: .start)
        let draft = try #require(model.editing?.draft)
        #expect(draft.text == "Look" && draft.files.count == 1)
        #expect(try Data(contentsOf: URL(fileURLWithPath: try #require(draft.files.first))) == picture)
        // One it was only told of is the same file.
        let own = rig.root.appendingPathComponent("a.png").path
        try picture.write(to: URL(fileURLWithPath: own))
        await model.edit(Turn(id: "u", role: .user, text: own + " Look", at: .now), at: .start)
        #expect(model.editing?.draft == ChatDraft(text: "Look", files: [own]))
        // So is one it has on record as well, with the path beside it (Codex): the work may be on that file.
        let both = Turn(id: "u", role: .user, text: "[Image #1] \(own) Look", at: .now, steps: turn.steps)
        await model.edit(both, at: .start)
        #expect(model.editing?.draft == ChatDraft(text: "Look", files: [own]))
        // Of more than its agent takes, all are there again.
        let more = Turn(
            id: "u", role: .user, text: "[Image #1]  \(own) \(own) \(own) Look", at: .now, steps: turn.steps)
        await model.edit(more, at: .start)
        #expect(model.editing?.draft == ChatDraft(text: "Look", files: [own, own, own]))
    }

    /// ⎋ in the message's own field, or in the one under the chat, leaves it as it was. Once it is on its way neither
    /// does, nor does Edit of another message: it would go on with nothing on the page to show it.
    @Test func aMessageOnItsWayKeepsItsPlace() async throws {
        let app = BareApp().app, model = ChatModel(id: "s", app: app)
        app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
        let edit = ChatEdit(
            turn: "u2", place: .start, draft: ChatDraft(text: "Ask twice"), rest: nil, sends: "Ask twice")
        model.editing = edit
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(
            rootView: VStack {
                ChatEditBox(model: model, edit: edit, main: ChatField.Handle())
                ChatFoot(model: model, field: ChatField.Handle())
            })
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let fields = view.allSubviews(of: NSTextView.self)
        #expect(fields.count == 2)
        for field in fields {
            model.editing = edit
            field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            #expect(model.editing == edit)
            model.editing?.sends = nil   // its agent didn't start
            field.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            #expect(model.editing == nil)
        }
        model.editing = edit
        await model.edit(Turn(id: "u0", role: .user, text: "Ask"), at: .start)
        #expect(model.editing == edit)
    }

    /// As a changed message is sent, the field under the chat has the keys. What is typed there while that one is on
    /// its way isn't sent, as it would come before it: the words stay in the field, whichever key or button. A changed
    /// message that couldn't be sent stands there before them, and ⌘Z takes back only that one.
    @Test func whatIsTypedMeanwhileStaysInTheField() async throws {
        let app = BareApp().app, model = ChatModel(id: "s", app: app), handle = ChatField.Handle()
        app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
        model.editing = ChatEdit(turn: "u", place: .start, draft: ChatDraft(text: "Ask twice"), rest: nil)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: ChatFoot(model: model, field: handle))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        model.editing?.sends = "Ask twice"
        #expect(try await waitFor { window.firstResponder is NSTextView })
        let text = try #require(window.firstResponder as? NSTextView)
        let undo = try #require(text.undoManager)
        undo.groupsByEvent = false   // no event ends a step here
        func step(_ change: () -> Void) {
            undo.beginUndoGrouping()
            change()
            undo.endUndoGrouping()
        }
        step { text.insertText("And keep the order", replacementRange: NSRange(location: 0, length: 0)) }
        let send = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36))
        func pressReturn() { text.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        func arrowIsOn() -> Bool? {
            spoken(in: view).first { $0.spokenWords == "Send" }?.value(forKey: "accessibilityEnabled") as? Bool
        }
        let keys: [@MainActor () -> Void] = [pressReturn, { _ = text.performKeyEquivalent(with: send) }]
        for press in keys {
            press()
            #expect(text.string == "And keep the order" && model.draft.text == text.string)
        }
        #expect(arrowIsOn() == false)
        step { model.giveBack("Ask twice") }
        #expect(text.string == "Ask twice\nAnd keep the order" && model.draft.text == text.string)
        undo.undo()
        #expect(text.string == "And keep the order" && model.draft.text == text.string && undo.canUndo)
        #expect(try await waitFor { arrowIsOn() == true })
        pressReturn()
        #expect(text.string.isEmpty)
    }

    /// The message's files go back with the chat, and then it goes in. When the user saved one since they pressed Edit,
    /// it is sent once more. When the chat is back and the files can't be, as the agent that came made a commit, the
    /// message isn't sent over them: its words are in the field under the chat.
    @Test(arguments: [true, false]) func anEditedMessageGoesInWithItsFilesBack(can: Bool) async throws {
        let rig = try await AppRig(files: ["queue.txt": "one\n"]), agent = FieldAgent(givesBack: false),
            projects = tmp()
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("agents"), commits = rig.root.path + "/commits"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let start = "[ -f '\(commits)' ] && git commit -q --allow-empty -m more; "
        try JSONEncoder().encode(
            AgentManifest(
                id: "claude", name: "Claude Code", command: "/bin/bash", args: ["-c", start + agent.args[1]],
                env: agent.env, sessionIdFlag: "--session-id", transcript: .claude)
        ).write(to: folder.appendingPathComponent("claude.json"))
        rig.daemon.agentUsage.conversations.homes.withLock { $0 = (projects, tmp()) }
        let chat = try await rig.client.call(SessionCreate(cwd: rig.repo, agent: "claude"))
        rig.app.sessions = [chat]
        let model = ChatModel(id: chat.id, app: rig.app)
        #expect(await model.send("Fix the queue"))
        #expect(try await waitFor(20) { agent.lines == ["Fix the queue"] && model.working })
        #expect(try await waitFor(20) { try await rig.client.call(SessionTurns(id: chat.id)).count == 1 })
        try rig.write("queue.txt", "two\n")
        let home = ClaudeHistory.folder(cwd: rig.repo, root: projects)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let at = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let id = chat.argv.last { UUID(uuidString: $0) != nil } ?? ""
        try #"{"type":"user","uuid":"u","timestamp":"\#(at)","message":{"content":"Fix the queue"}}"#.write(
            to: home.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
        await model.stop()
        #expect(try await waitFor { !model.working })
        await model.refresh()
        await model.edit(try #require(model.turns.first), at: .start)
        #expect(model.editing?.files?.paths == ["queue.txt"])
        if !can { FileManager.default.createFile(atPath: commits, contents: nil) }
        model.editing?.draft.text = "Fix it twice"
        try rig.write("queue.txt", "two of them\n")
        await model.sendEdited()
        #expect(model.editing?.sends == nil && model.editing?.files?.paths == ["queue.txt"] && agent.lines.count == 1)
        await model.sendEdited()
        #expect(model.editing == nil && model.draft.text == (can ? "" : "Fix it twice"))
        let text = try String(contentsOfFile: rig.repo + "/queue.txt", encoding: .utf8)
        #expect(text == (can ? "one\n" : "two of them\n"))
        #expect(try await waitFor(20) { agent.lines.count == (can ? 2 : 1) })
        #expect(agent.lines.last == (can ? "Fix it twice" : "Fix the queue"))
    }

    /// A message that can't be changed any more, as no copy can end before it: the agent isn't stopped for nothing.
    @Test func anAgentWorksOnWhenAMessageCantBeChanged() async throws {
        let rig = try await AppRig(files: [:]), agent = FieldAgent()
        defer { rig.done() }
        let folder = rig.root.appendingPathComponent("agents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(
            AgentManifest(id: "asker", name: "Asker", command: "/bin/bash", args: agent.args, env: agent.env)
        ).write(to: folder.appendingPathComponent("asker.json"))
        rig.app.sessions = [try await rig.client.call(SessionCreate(cwd: rig.repo, agent: "asker"))]
        let model = ChatModel(id: rig.app.sessions[0].id, app: rig.app)
        #expect(await model.send("Fix the queue"))
        #expect(try await waitFor(20) { agent.lines == ["Fix the queue"] && model.working })
        let answer = ChatAnswer(ended: .distantPast, began: nil, after: nil)
        model.editing = ChatEdit(turn: "u", place: .after(answer), draft: ChatDraft(text: "Fix it twice"), rest: nil)
        await model.sendEdited()
        #expect(agent.keys.isEmpty && model.working && model.editing?.sends == nil && model.editing != nil)
        // Nor is what waits sent before a changed message that is on its way.
        _ = try await rig.client.call(SessionNext(id: model.id, add: "And its name"))
        model.editing?.sends = "Fix it twice"
        await model.sendNow("And its name")
        #expect(try await rig.client.call(SessionList()).first?.next == ["And its name"])
        model.editing?.sends = nil
        await model.sendNow("And its name")
        #expect(try await waitFor(20) { agent.lines == ["Fix the queue", "And its name"] })
    }
}

private func mark(_ id: String, _ at: Double) -> SessionTurns.Mark {
    .init(
        id: id, session: "s", tree: "t", head: "h", folder: "/tmp", prompt: "", at: Date(timeIntervalSince1970: at))
}

/// A changed file opens against the copy its own turn began with. Kelp dates that when it is finished: the turn's first
/// step may have come before.
@Test(
    arguments: [
        (100.1, "own"), (105, "own"), (99, "before"), (201, "woken"), (300.05, "next"),
        (5, nil)   // from before the first copy
    ] as [(Double, String?)])
func aFileOpensAgainstTheCopyOfItsOwnTurn(step: Double, copy: String?) {
    let marks = [mark("next", 300.2), mark("woken", 200), mark("own", 100.2), mark("before", 40)]   // newest first
    let sent = [0, 39.9, 100, 300].map(Date.init(timeIntervalSince1970:))
    #expect(ChatModel.mark(marks, before: Date(timeIntervalSince1970: step), sent: sent)?.id == copy)
}

/// The files go back to where the message's own turn began, also when a turn the chat went back from began near it.
@Test func theTurnOfAMessageIsTheOneThatBeganWithIt() {
    let marks = [mark("new", 200), mark("left", 100.2), mark("first", 10)]   // newest first
    #expect(ChatEdit.mark(marks, at: Date(timeIntervalSince1970: 99))?.id == "left")
    #expect(ChatEdit.mark(marks, at: Date(timeIntervalSince1970: 201))?.id == "new")
    #expect(ChatEdit.mark(marks, at: Date(timeIntervalSince1970: 900)) == nil)
}

/// A changed message never leaves the page while it is sent: its box is where it stood, until the chat is back before
/// it, and then the message is at the chat's end.
@MainActor @Test func aChangedMessageStaysOnThePageWhileItIsSent() {
    let model = ChatModel(id: "s", app: AppModel(builtins: [])), turns = turns("uaua")
    model.show(.init(turns: turns, more: false, known: true))
    let draft = ChatDraft(text: "Ask twice")
    model.editing = ChatEdit(turn: "u2", place: .start, draft: draft, rest: nil, sends: "Ask twice")
    #expect(model.sent.isEmpty)
    model.show(.init(turns: Array(turns.prefix(2)), more: false, known: true))
    #expect(model.sent == ["Ask twice"])
    model.editing?.sends = nil   // its agent didn't start
    #expect(model.sent.isEmpty)
}

/// A version the chat left stands under the message sent after it, which took its place, however often it was changed.
@Test func theVersionsLeftStandUnderWhatReplacedThem() {
    func left(_ id: String, _ at: Double) -> EarlierChat {
        .init(conversation: id, at: Date(timeIntervalSince1970: at), answers: 1, files: 0)
    }
    let turns = turns("uaua")   // sent at 0 and 20
    let found = ChatEdit.versions([left("a", 12), left("b", 15), left("c", 99)], turns)
    #expect(found.mapValues { $0.map(\.conversation) } == ["u2": ["a", "b"], "": ["c"]])
}

extension OneAtATime {
    /// The box a message is changed in has the keys. Once it is sent they aren't its own any more, though its pane is
    /// drawn anew as the new chat opens beside it.
    @Test(arguments: [nil, "Ask twice"]) func theBoxHasTheKeysUntilItIsSent(sends: String?) async throws {
        let model = ChatModel(id: "s", app: BareApp().app)
        let edit = ChatEdit(turn: "u", place: .start, draft: ChatDraft(text: "Ask twice"), rest: nil, sends: sends)
        model.editing = edit
        var isThere = false
        let box = ChatEditBox(model: model, edit: edit, main: ChatField.Handle())
        let view = NSHostingView(rootView: box.onAppear { isThere = true })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        #expect(try await waitFor { isThere && (sends != nil || window.firstResponder is NSTextView) })
        #expect(window.firstResponder is NSTextView == (sends == nil))
    }

    /// A message on its way to a new chat leaves this one as it is, so its box doesn't say that the chat goes back.
    @Test func onlyAChatThatGoesBackSaysSo() async throws {
        let model = ChatModel(id: "s", app: BareApp().app)
        model.editing = ChatEdit(turn: "u", place: .start, draft: ChatDraft(text: "Ask twice"), rest: nil)
        await model.sendEdited(apart: true)   // nothing starts it here
        var edit = try #require(model.editing)
        #expect(edit.apart && edit.sends == nil)
        func says() -> Bool {
            let view = NSHostingView(
                rootView: ChatEditBox(model: model, edit: edit, main: ChatField.Handle()).frame(width: 500))
            view.frame.size = view.fittingSize
            view.layoutSubtreeIfNeeded()
            return spoken(in: view).contains { $0.spokenWords == "Going back…" }
        }
        edit.sends = "Ask twice"
        #expect(!says())
        edit.apart = false
        #expect(says())
    }

    /// The box names what the agent left running, which ends when the message is sent here.
    @Test(arguments: [([], nil), (["npm run dev"], "Also stops npm run dev."), (["a", "b"], "Also stops a and b.")])
    func theBoxSaysWhatElseStops(runs: [String], words: String?) throws {
        let app = BareApp().app, model = ChatModel(id: "s", app: app)
        app.sessions = [Session(id: "s", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        app.sessions[0].background = runs
        let edit = ChatEdit(turn: "u", place: .start, draft: ChatDraft(text: "Ask twice"), rest: nil)
        let view = NSHostingView(
            rootView: ChatEditBox(model: model, edit: edit, main: ChatField.Handle()).frame(width: 500))
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        #expect(spoken(in: view).compactMap(\.spokenWords).first { $0.hasPrefix("Also stops") } == words)
    }

    /// What leaves the chat with a message that is being changed fades: the answer to it, and all after that.
    @Test func whatFollowsAChangedMessageFades() async throws {
        let app = BareApp().app, model = ChatModel(id: "s", app: app)
        app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude", status: .done)]
        model.show(.init(turns: turns("uauaua"), more: false, known: true))
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle()))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 600), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = view
        /// How far each answer stands out from the page.
        func inks() throws -> [Double] {
            try ["Said 1", "Said 3", "Said 5"].map { words in
                let said = try #require(spoken(in: view).first { $0.spokenWords == words })
                let box = view.convert(window.convertFromScreen(said.spokenFrame), from: nil)
                let map = try #require(view.bitmapImageRepForCachingDisplay(in: box))
                view.cacheDisplay(in: box, to: map)
                let dark = (0..<map.pixelsWide).flatMap { x in
                    (0..<map.pixelsHigh).compactMap { y in
                        map.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                            .map { $0.alphaComponent * (1 - $0.brightnessComponent) }
                    }
                }
                return (dark.max() ?? 0) - (dark.min() ?? 0)
            }
        }
        #expect(try await waitFor(10) { spoken(in: view).contains { $0.spokenWords == "Said 5" } })
        let before = try inks()
        #expect(before.allSatisfy { $0 > 0.3 }, "\(before)")
        model.editing = ChatEdit(turn: "u2", place: .start, draft: ChatDraft(text: "Ask 2"), rest: nil)
        #expect(try await waitFor(10) { window.firstResponder is NSTextView })
        let shares = zip(try inks(), before).map { $0 / $1 }, faded = InkShade.other.rawValue
        #expect(zip(shares, [1, faded, faded]).allSatisfy { abs($0 - $1) < 0.1 }, "\(shares)")
    }

    /// The version's line comes with the changed message, and is where it stays once the agent has that: nothing moves.
    @Test func theVersionLeftIsNamedWithTheMessageOnItsWay() async throws {
        let app = BareApp().app, model = ChatModel(id: "s", app: app), turns = turns("uaua")   // sent at 0 and 20
        app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude", status: .done)]
        app.sessions[0].earlier = [
            .init(conversation: "a", at: Date(timeIntervalSince1970: 15), answers: 2, files: 0)
        ]
        model.editing = ChatEdit(
            turn: "gone", place: .start, draft: ChatDraft(text: "Ask 2"), rest: nil, sends: "Ask 2")
        model.show(.init(turns: Array(turns.prefix(2)), more: false, known: true))
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle()))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 600), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        func place() -> NSRect? {
            spoken(in: view).first { $0.spokenWords == "Earlier version: 2 answers" }?.spokenFrame
        }
        #expect(try await waitFor(10) { place() != nil })
        let before = place()
        model.editing = nil
        model.show(.init(turns: turns, more: false, known: true))
        #expect(try await waitFor(10) { model.onPage.contains("a3") })
        #expect(place() == before)
    }
}

/// One file that can go back is named.
@Test(
    arguments: [
        (["/p/src/Queue.swift"], 0, "Put Queue.swift back too"), (["a", "b"], 0, "Put 2 files back too"),
        (["a"], 1, "Put 1 files and the database back too"), ([], 1, "Put the database back too")
    ] as [([String], Int, String)])
func whatGoesBackWithTheMessageIsNamed(paths: [String], databases: Int, words: String) {
    #expect(ChatEdit.words(.init(turn: "t", paths: paths, databases: databases)) == words)
}

@Test(arguments: [
    (2, 3, "Earlier version: 2 answers, 3 files"), (2, 0, "Earlier version: 2 answers"), (0, 0, "Earlier version")
])
func anEarlierVersionSaysWhatItHeld(answers: Int, files: Int, words: String) {
    #expect(ChatVersionLine.words(.init(conversation: "a", at: Date(), answers: answers, files: files)) == words)
}

/// The chat holds only the start of a long message, which isn't what was asked: unread, it can't be edited.
@MainActor @Test func aMessageThatCantBeReadWholeIsNotEdited() async {
    _ = NSApplication.shared   // the banner that says why looks for a window
    let app = AppModel(builtins: [])
    app.sessions = [Session(id: "s", cwd: "/tmp", command: "claude", agent: "claude")]
    let model = ChatModel(id: "s", app: app)   // no daemon answers
    await model.edit(Turn(id: "u", role: .user, text: "The start of a long…"), at: .start)
    #expect(model.editing == nil)
}
