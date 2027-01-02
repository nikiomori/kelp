import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit

private func question(_ words: String, several: Bool = false) -> SessionQuestion {
    .init(question: words, options: ["a", "b", "c"].map { .init(label: $0) }, several: several)
}

/// Questions are gone through in order, each needs an answer, and what was picked is there again after Back.
@Test func severalQuestionsAreAnsweredInTurn() {
    var sheet = ChatSheet([question("One?"), question("Two?", several: true), question("Three?")])
    sheet.forward()
    #expect(sheet.index == 0 && sheet.answers == nil)   // not answered yet
    sheet.tick(1)
    sheet.tick(2)   // one answer: it takes the place of the one before
    sheet.forward()
    #expect(sheet.index == 1 && !sheet.isLast && sheet.title.contains("Two?"))
    for option in [2, 0, 1, 1] { sheet.tick(option) }
    sheet.forward()
    sheet.say("something else")
    #expect(sheet.isLast && sheet.answers == ["One?": ["c"], "Two?": ["a", "c"], "Three?": ["something else"]])
    sheet.tick(0)   // a pick takes the place of the words
    #expect(sheet.answers?["Three?"] == ["a"])
    sheet.back()
    #expect(sheet.isTicked(0) && !sheet.isTicked(1) && sheet.isTicked(2))
    sheet.back()
    sheet.back()
    #expect(sheet.index == 0 && sheet.isTicked(2))
}

/// The arrows pick in a question of one answer, starting with the first; where several can be ticked they do nothing.
@Test(arguments: [(false, [1], [0]), (false, [1, 1], [1]), (false, [1, -1], [2]), (true, [1, 1], [])])
func theArrowsPickOneAnswer(several: Bool, keys: [Int], ticked: [Int]) {
    var sheet = ChatSheet([question("One?", several: several)])
    for key in keys { sheet.move(key) }
    #expect((0..<3).filter(sheet.isTicked) == ticked && sheet.title == "One?")
}

/// A digit typed first picks its answer. One that is no answer's, or a question with none to pick, takes it as words.
@Test(
    arguments: [
        ("1", 3, 0), ("3", 3, 2), ("4", 3, nil), ("0", 3, nil), ("3", 0, nil), ("a", 3, nil),
        ("-9223372036854775808", 3, nil)
    ] as [(String, Int, Int?)])
func aDigitPicksItsAnswer(typed: String, count: Int, picked: Int?) {
    #expect(ChatSheet.answer(typed, of: count) == picked)
}

extension OneAtATime {
    /// A message waits only while the agent is in the middle of a turn it hasn't answered.
    @Test func aMessageWaitsOnlyForATurnUnderWay() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        func holds(_ status: AgentStatus, answered: Bool? = nil) -> Bool {
            var session = Session(id: "a", cwd: "/p", command: "claude", agent: "claude", status: status)
            session.answered = answered
            app.sessions = [session]
            return model.holdsMessages
        }
        #expect(holds(.working) && !holds(.working, answered: true) && !holds(.done) && !holds(.waiting))
    }

    /// Several questions show in the chat; words typed answer the one shown and go on to the next.
    @Test func typedWordsAnswerTheQuestionShown() async {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var session = Session(id: "a", cwd: "/p", command: "claude", agent: "claude", status: .waiting)
        session.summary = "One?"
        app.sessions = [session]
        let first = model.card   // the answers come a moment after the question (oh-my-pi), and set the card up again
        session.questions = [question("One?"), question("Two?")]
        app.sessions = [session]
        #expect(first?.question == "One?" && first != model.card)
        await model.arm(model.card?.question)
        #expect(model.asks == .look && model.waitsForAnswer && model.sheet?.index == 0)
        #expect(await model.send("my own answer"))
        #expect(model.sheet?.index == 1)
        model.sheet?.back()
        #expect(model.sheet?.typed == "my own answer")
        await model.arm(nil)
        #expect(model.sheet == nil)
    }

    /// What an agent asks before it starts (Pi's "Trust project folder?") is the terminal's: words sent from the chat
    /// wait for its answer, and close nothing.
    @Test func whatIsAskedFirstIsTheTerminals() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        var session = Session(id: "a", cwd: "/p", command: "pi", agent: "pi", status: .waiting)
        session.summary = "Trust project folder?"
        app.sessions = [session]
        #expect(model.asks == .look)
        model.show(.init(turns: [], more: false, known: false, asksFirst: true))
        #expect(model.asks == nil && model.asksFirst)
        app.sessions[0].choices = ["Yes", "No"]   // read off its screen: the chat asks it
        #expect(model.asks == .choices(["Yes", "No"]) && !model.asksFirst && model.waitsToStart)
        app.sessions[0].summary = PlanAsk.question   // from before it was started again: words change it at once
        #expect(!model.waitsToStart)
        app.sessions[0].choices = nil
        app.sessions[0].summary = "Trust project folder?"
        #expect(model.asksFirst)
        app.sessions[0].status = .idle   // it was answered: nothing blinks until the conversation is read again
        #expect(!model.asksFirst)
        model.show(.init(turns: [], more: false, known: false, asksFirst: true))   // one the row can't tell
        #expect(model.asksFirst)
        app.sessions[0].status = .exited   // it was told No
        #expect(!model.asksFirst)
    }

    /// A message waits over the field at a question, and can't be sent before that is answered: its Send Now looks off.
    /// Nor before a changed message that is on its way.
    @Test func sendNowIsDimAtAQuestion() throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        func ink(_ status: AgentStatus) throws -> Double {
            app.sessions = [Session(id: "a", cwd: "/p", command: "claude", agent: "claude", status: status)]
            (app.sessions[0].next, app.sessions[0].choices) = (["Fix it"], status == .waiting ? ["Yes", "No"] : nil)
            #expect((model.asks != nil) == (status == .waiting))
            let host = NSHostingView(rootView: ChatNext(model: model, field: .init()).frame(width: 400))
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            let map = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: map)
            return (0..<map.pixelsWide).flatMap { x in
                (0..<map.pixelsHigh).map { map.colorAt(x: x, y: $0).map { Double($0.alphaComponent) } ?? 0 }
            }.reduce(0, +)
        }
        let working = try ink(.working)
        #expect(try ink(.waiting) < working * 0.98)
        model.editing = ChatEdit(turn: "u", place: .start, draft: ChatDraft(), rest: nil, sends: "Fix it twice")
        #expect(try ink(.working) < working * 0.98)
    }

    /// Send Now says what becomes of the work. Most agents read the message at their next step, three break off an answer
    /// they are writing for it, and one at rest gets it at once, as one does of which nobody knows how it takes one.
    @Test(arguments: [
        ("claude", AgentStatus.working, "The agent reads it at its next step, without stopping"),
        ("codex", .working, "The agent reads it at its next step, and breaks off an answer it is writing"),
        ("fx", .working, "The agent reads it at its next step, and breaks off an answer it is writing"),
        ("hermes", .working, "The agent reads it at its next step, and breaks off an answer it is writing"),
        ("codex", .idle, "The agent gets it now"), ("droid", .working, "The agent gets it now"),
        ("claude", .waiting, "Claude Code waits for your answer first")
    ])
    func sendNowSaysWhatItDoes(agent: String, status: AgentStatus, says: String) throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", cwd: "/p", command: agent, agent: agent, status: status)]
        (app.sessions[0].next, app.sessions[0].choices) = (["Fix it"], status == .waiting ? ["Yes", "No"] : nil)
        let host = NSHostingView(rootView: ChatNext(model: model, field: .init()).frame(width: 400))
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        let button = try #require(spoken(in: host).first { $0.spokenWords == "Send Now" })
        #expect(button.value(forKey: "accessibilityHelp") as? String == says)
    }

    /// What is sent to an agent with no account is held over the field, and shows there alone.
    @Test func whatWaitsForASignInShowsOnce() {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", cwd: "/p", command: "droid", agent: "droid", status: .waiting)]
        model.show(.init(turns: [], more: false, known: false, asksFirst: true, signIn: true))
        model.sending = ["Fix it"]
        #expect(model.asksFirst && model.sent == ["Fix it"])
        (app.sessions[0].next, app.sessions[0].nextHeld) = (["Fix it"], 1)
        #expect(model.sent.isEmpty)
    }
}

extension AppOfItsOwn {
    /// Words typed before the agent starts are a message, which waits in the chat for its question's answer. They close
    /// nothing: ⎋ there quits the agent. Once it is answered they show as sent, though nothing is written yet to read.
    @Test func wordsBeforeTheStartAreAMessage() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        var session = try await rig.client.call(SessionCreate(cwd: rig.repo, command: "/bin/cat"))
        (session.status, session.summary, session.choices) = (.waiting, "Trust this folder?", ["Yes", "No"])
        rig.app.sessions = [session]
        let model = ChatModel(id: session.id, app: rig.app)
        model.show(.init(turns: [], more: false, known: false, asksFirst: true))
        #expect(model.asks == .choices(["Yes", "No"]))
        #expect(await model.send("Look at the queue"))
        #expect(model.sent == ["Look at the queue"])
        let live = try #require(rig.daemon.sessions.existing(session.id))
        func screen() -> String { live.state.withLock { String(decoding: $0.ring, as: UTF8.self) } }
        #expect(try await waitFor { screen().contains("Look at the queue") })
        #expect(!screen().contains("^["))
        await model.load()
        #expect(!model.waitsToStart && model.sent == ["Look at the queue"])
    }

    /// Words typed to one question are its answer: the hook that waits for it gets them, and nothing goes to the
    /// terminal, whose Esc would close the question.
    @Test func typedWordsAnswerOneQuestion() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let client = rig.client
        let id = try await client.call(SessionCreate(cwd: rig.repo, command: "/bin/cat")).id
        let options = JSONValue.array([.object(["label": "a"]), .object(["label": "b"])])
        let asked = JSONValue.object(["question": "One?", "options": options])
        _ = try await client.call(
            "session.hook",
            .object([
                "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
                "notification": .object([
                    "notification_type": "permission_request", "tool_name": "AskUserQuestion",
                    "tool_input": .object(["questions": .array([asked])])
                ])
            ]))
        let hook = Task { try await client.call(SessionPermissionWait(id: id)) }
        let permissions = rig.daemon.sessions.permissions
        #expect(try await waitFor { permissions.waits.withLock { $0[id] != nil } })
        rig.app.sessions = try await client.call(SessionList())
        let model = ChatModel(id: id, app: rig.app)
        #expect(model.waitsForAnswer)
        #expect(await model.send("my own answer"))
        try #require(permissions.waits.withLock { $0[id] == nil })   // else its hook waits for minutes
        #expect(try await hook.value == #"{"One?":"my own answer"}"#)
    }

    /// A held message that is sent at once is no answer: at a permission that came by then it would say No. It waits on.
    @Test func sendNowAnswersNothing() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let client = rig.client, id = try await client.call(SessionCreate(cwd: rig.repo, command: "/bin/cat")).id
        _ = try await client.call(SessionNext(id: id, add: "And the docs"))
        _ = try await client.call(
            "session.hook",
            .object([
                "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
                "notification": .object([
                    "notification_type": "permission_request", "tool_name": "Bash",
                    "tool_input": .object(["command": "touch a.txt"])
                ])
            ]))
        let hook = Task { try await client.call(SessionPermissionWait(id: id)) }
        let permissions = rig.daemon.sessions.permissions
        #expect(try await waitFor { permissions.waits.withLock { $0[id] != nil } })
        rig.app.sessions = try await client.call(SessionList())
        let model = ChatModel(id: id, app: rig.app)
        #expect(model.asks == .permission)
        await model.sendNow("And the docs")
        #expect(try await client.call(SessionList()).first?.next == ["And the docs"])
        #expect(try await client.call(SessionChoose(id: id, answer: "allow")))   // else its hook waits for minutes
        #expect(try await hook.value == "allow")
    }
}
