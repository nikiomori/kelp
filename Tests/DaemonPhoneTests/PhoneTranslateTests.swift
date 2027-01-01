import AgentData
import Core
import CorePhone
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// A chat in the reader's language on a phone: Kelp's window translates, and keeps the switch.

extension PhoneBridge {
    fileprivate func read(in mine: [String]) { translations.mine = mine }
    /// The turns' words as the phone gets them, with those being written (`saying`), and how the switch stands.
    fileprivate func words(
        of turns: [ConversationTurns.Turn], saying: String? = nil, in session: Session
    ) -> ([String], JSONValue?) {
        var turns = turns, said = saying ?? ""
        let state = translate(&turns, saying: &said, of: session)
        return (turns.map(\.text) + (saying == nil ? [] : [said]), state)
    }
    fileprivate var asksNothing: Bool { translations.busy.isEmpty }
}

/// Stands in for Kelp's window: it says a text in capitals, or can't, and saves the switch before it answers. It never
/// answers for texts that start with `held`.
private func window(
    _ root: URL, translates: Bool = true, lacks: Bool = false, held: String = "none",
    asked: @escaping @Sendable ([String]) -> Void = { _ in }
) async throws -> RPCClient {
    let window = try client(root)
    window.onNotification = { name, sent in
        guard name == PhoneTranslateEvent.name, let request = sent["request"]?.string else { return }
        func words(_ from: JSONValue, _ key: String) -> [String] { from[key]?.array?.compactMap(\.string) ?? [] }
        let session = sent["session"]?.string ?? ""
        let asks = (sent["asks"]?.array ?? []).flatMap { words($0, "says") + words($0, "answers") }
        let texts = words(sent, "texts") + asks
        if let on = sent["on"]?.bool {
            window.notify(StateSet(key: StateKeys.chatTranslated, value: .object([session: .bool(on)])))
        }
        asked(texts)
        if texts.contains(where: { $0.hasPrefix(held) }) { return }
        let made = translates ? Dictionary(texts.map { ($0, $0.uppercased()) }) { $1 } : [:]
        window.notify(PhoneTranslated(request: request, texts: made, lacks: lacks))
    }
    _ = try await window.call("ui.publish", .obj(["state": .obj([:])]))
    return window
}

private let turns = [
    ConversationTurns.Turn(role: .user, text: "Why?"), .init(role: .agent, text: "The loop."),
    .init(role: .did, text: "Read 1 file"), .init(role: .agent, text: "Fixed.")
]

/// The switch is the one of the Mac's chat. With it on, the agent's words come translated as the window makes them, and
/// stay so once Kelp is closed. What is said then comes as it was written, with the reason.
@Test func aPhoneReadsAChatInItsReadersLanguage() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let bridge = f.w.d.sessions.phone, session = try #require(f.w.d.sessions.existing(f.id)?.snapshot)
    await bridge.read(in: ["en-US"])
    #expect(await bridge.words(of: turns, in: session).1 == nil, "English alone: there is no switch")
    await bridge.read(in: ["en-US", "ru-US"])
    #expect(await bridge.words(of: turns, in: session).1 == .object(["to": "ru", "on": false, "off": "closed"]))
    #expect(try await f.post("translate", .object(["on": true])).status == 503)

    let kelp = try await window(f.w.root)
    #expect(await bridge.words(of: turns, in: session).1 == .object(["to": "ru", "on": false]))
    #expect(try await f.post("translate", .object([:])).status == 400)
    #expect(try await f.post("translate", .object(["on": true])).status == 204)
    let first = await bridge.words(of: turns, in: session)
    #expect(first.0 == turns.map(\.text) && first.1 == .object(["to": "ru", "on": true, "left": true]))
    let whole = ["Why?", "THE LOOP.", "Read 1 file", "FIXED."]
    let on: JSONValue = .object(["to": "ru", "on": true])
    #expect(try await waitFor { await bridge.words(of: turns, in: session) == (whole, on) })

    kelp.close()
    let more = turns + [.init(role: .agent, text: "Anything else?")]
    let closed: JSONValue = .object(["to": "ru", "on": true, "left": true, "off": "closed"])
    #expect(try await waitFor { await bridge.words(of: more, in: session) == (whole + ["Anything else?"], closed) })
}

/// A phone's read of a chat holds the words as they are translated and how the switch stands, which it also says when
/// the phone shows those words already.
@Test func aPhonesReadHoldsTheTranslation() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let bridge = f.w.d.sessions.phone, claude = tmp()
    f.w.d.agentUsage.conversations.homes.withLock { $0 = (claude, tmp()) }
    let chat = Session(cwd: f.folder, command: "claude", agent: "claude", argv: ["claude", "--session-id", "abc"])
    let folder = ClaudeHistory.folder(cwd: f.folder, root: claude)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try #"""
    {"type":"user","timestamp":"2026-11-12T05:00:00.000Z","message":{"content":"Why?"}}
    {"type":"assistant","message":{"content":[{"type":"text","text":"The loop."}]}}
    """#.write(to: folder.appendingPathComponent("abc.jsonl"), atomically: true, encoding: .utf8)
    await bridge.read(in: ["ru"])
    let kelp = try await window(f.w.root)
    defer { kelp.close() }
    kelp.notify(StateSet(key: StateKeys.chatTranslated, value: .object([chat.id: true])))
    let on: JSONValue = .object(["to": "ru", "on": true])
    #expect(try await waitFor { await bridge.conversationFields(of: chat)["translate"] == on })
    let read = await bridge.conversationFields(of: chat), print = try #require(read["conversation"]?.string)
    #expect(read["turns"]?.array?.map { $0["text"]?.string } == ["Why?", "THE LOOP."])
    let again = await bridge.conversationFields(of: chat, seen: print)
    #expect(again == ["conversation": .string(print), "same": true, "translate": on])
}

/// What the agent asks comes beside the turns, by what its words were, so that an answer goes back as it was written:
/// all of it at once. The line an answered question leaves in the chat is in the reader's language too.
@Test func aPhoneReadsAQuestionInItsReadersLanguage() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let bridge = f.w.d.sessions.phone
    var session = try #require(f.w.d.sessions.existing(f.id)?.snapshot)
    (session.status, session.summary) = (.waiting, "Which layout?")
    (session.choices, session.choiceNotes) = (["Grid (Recommended)", "List"], ["In columns", ""])
    var note = ChatNotice(.answered, "Which font?", more: "Thin: Light\nThick")
    note.answer = "Thin"
    var answered = ConversationTurns.Turn(role: .did, text: note.words)
    answered.note = note
    await bridge.read(in: ["ru"])
    let kelp = try await window(f.w.root)
    defer { kelp.close() }
    #expect(try await f.post("translate", .object(["on": true])).status == 204)
    let first = await bridge.words(of: [answered], in: session)
    #expect(first.0 == [note.words] && first.1 == .object(["to": "ru", "on": true, "left": true]))
    let told: JSONValue = .object([
        "Which layout?": "WHICH LAYOUT?", "In columns": "IN COLUMNS", "Grid": "GRID", "List": "LIST"
    ])
    let whole: JSONValue = .object(["to": "ru", "on": true, "told": told])
    #expect(
        try await waitFor { await bridge.words(of: [answered], in: session) == ([note.words.uppercased()], whole) })
}

/// Of a message that is being written a paragraph is translated once it is whole. The finished message has those, and
/// only the others are asked for.
@Test func aMessageIsTranslatedWhileItIsWritten() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let bridge = f.w.d.sessions.phone, session = try #require(f.w.d.sessions.existing(f.id)?.snapshot)
    await bridge.read(in: ["ru"])
    let asked = OSAllocatedUnfairLock(initialState: Set<String>())
    let kelp = try await window(f.w.root) { texts in asked.withLock { $0.formUnion(texts) } }
    defer { kelp.close() }
    #expect(try await f.post("translate", .object(["on": true])).status == 204)
    let on: JSONValue = .object(["to": "ru", "on": true]), before = ["Why?", "THE LOOP.", "Read 1 file", "FIXED."]
    #expect(
        try await waitFor {
            await bridge.words(of: turns, saying: "One is whole.\n\nTwo is", in: session)
                == (before + ["ONE IS WHOLE.\n\nTwo is"], on)
        })
    let finished = turns + [.init(role: .agent, text: "One is whole.\n\nTwo is too.")]
    let made = "ONE IS WHOLE.\n\nTWO IS TOO."
    #expect(try await waitFor { await bridge.words(of: finished, in: session).0.last == made })
    #expect(asked.withLock { $0 } == ["The loop.", "Fixed.", "One is whole.", "Two is too."])
}

/// A phone with the chat open has them as they are translated.
@Test func aPhoneReadsWhatIsWrittenInItsReadersLanguage() async throws {
    let claude = try await TellingClaude(), f = claude.f, page = claude.page
    defer { f.w.d.stop() }
    await page.bridge.read(in: ["ru"])
    let kelp = try await window(f.w.root)
    defer { kelp.close() }
    #expect(try await f.post("translate", .object(["on": true])).status == 204)
    try claude.asked("Why?")
    try await claude.turn("working")
    try await claude.say("a", 0, "The loop.\n\nIt **ends")
    #expect(try await page.shows(["Why?", "THE LOOP.\n\nIt **ends**"]))
    #expect(page.answer["translate"] == .object(["to": "ru", "on": true]))
}

/// The window can't translate, or its Mac doesn't have the languages yet: the words stay as they are, the phone says
/// why, and the window isn't asked again at once.
@Test(arguments: [(false, "failed"), (true, "language")]) func aPhoneSaysWhyItShowsTheOriginal(
    lacks: Bool, why: String
) async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let bridge = f.w.d.sessions.phone, session = try #require(f.w.d.sessions.existing(f.id)?.snapshot)
    await bridge.read(in: ["ru"])
    let kelp = try await window(f.w.root, translates: false, lacks: lacks)
    defer { kelp.close() }
    #expect(try await f.post("translate", .object(["on": true])).status == 204)
    let original: JSONValue = .object(["to": "ru", "on": true, "left": true, "off": .string(why)])
    #expect(try await waitFor { await bridge.words(of: turns, in: session) == (turns.map(\.text), original) })
    #expect(try await f.post("translate", .object(["on": true])).status == 204)
    let anew = await bridge.words(of: turns, in: session)
    #expect(anew.1 == .object(["to": "ru", "on": true, "left": true]), "asked again after the switch")
}

/// A chat doesn't wait for another's words. Kelp closed over some of them is no failure: opened again, it goes on.
@Test func aChatIsTranslatedBesideAnother() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let bridge = f.w.d.sessions.phone, session = try #require(f.w.d.sessions.existing(f.id)?.snapshot)
    var other = session
    other.id = "other"
    await bridge.read(in: ["ru"])
    let kelp = try await window(f.w.root, held: "Slow")
    let slow = [ConversationTurns.Turn(role: .agent, text: "Slow one.")]
    kelp.notify(StateSet(key: StateKeys.chatTranslated, value: .object([f.id: true, "other": true])))
    let on: JSONValue = .object(["to": "ru", "on": true])
    let waits: JSONValue = .object(["to": "ru", "on": true, "left": true])
    #expect(try await waitFor { await bridge.words(of: slow, in: other).1 == waits })
    #expect(try await waitFor { await bridge.words(of: turns, in: session).1 == on })

    kelp.close()
    #expect(try await waitFor { await bridge.asksNothing })
    let again = try await window(f.w.root)
    defer { again.close() }
    #expect(try await waitFor { await bridge.words(of: slow, in: other) == (["SLOW ONE."], on) })
}

/// The newest words come first, then ever more at once: each time the page reads the whole conversation again. It is
/// never more than macOS translates while the answer is waited for.
@Test func aLongChatIsTranslatedFromItsEnd() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let bridge = f.w.d.sessions.phone, session = try #require(f.w.d.sessions.existing(f.id)?.snapshot)
    await bridge.read(in: ["ru"])
    let most = OSAllocatedUnfairLock(initialState: 0)
    let kelp = try await window(f.w.root) { texts in
        most.withLock { $0 = max($0, texts.reduce(0) { $0 + $1.utf8.count }) }
    }
    defer { kelp.close() }
    #expect(try await f.post("translate", .object(["on": true])).status == 204)
    let filler = String(repeating: "b", count: 2000)
    let long = (0..<40).map { ConversationTurns.Turn(role: .agent, text: "a\($0) " + filler) }
    var made: [Int] = [], fromTheEnd = true
    #expect(
        try await waitFor {
            let words = await bridge.words(of: long, in: session).0
            let now = words.count { $0.hasPrefix("A") }
            if !words.suffix(now).allSatisfy({ $0.hasPrefix("A") }) { fromTheEnd = false }
            if made.last != now { made.append(now) }
            return now == long.count
        })
    #expect(fromTheEnd && made.count <= 6 && made.contains { (1...4).contains($0) }, "\(made)")
    #expect(most.withLock { $0 } < 36 << 10)
}
