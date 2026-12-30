import AgentData
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

// An agent's words on a phone while it writes them.

/// The page of a phone with a chat open: it asks with what it shows, and takes what changed.
final class PhonePage {
    let bridge: PhoneBridge, id: String
    private(set) var turns: [JSONValue] = [], answer: [String: JSONValue] = [:]
    /// How often it got the whole conversation.
    private(set) var wholes = 0
    var shown: [String] { turns.compactMap { $0["text"]?.string } }

    init(_ bridge: PhoneBridge, _ id: String) { (self.bridge, self.id) = (bridge, id) }

    func ask(wait: TimeInterval = 1) async throws {
        answer = try #require(await bridge.liveFields(of: id, seen: answer["conversation"]?.string, wait: wait))
        if let all = answer["turns"]?.array { (turns, wholes) = (all, wholes + 1) }
        if answer["changed"] != nil { turns = Self.taking(answer, turns) }
    }
    /// Asks until it shows `words`.
    func shows(_ words: [String]) async throws -> Bool {
        try await waitFor(10) {
            try await ask()
            return shown == words
        }
    }

    /// `turns` with what an answer says changed, as app.js takes it.
    static func taking(_ answer: [String: JSONValue], _ turns: [JSONValue]) -> [JSONValue] {
        var turns = Array(turns.dropFirst(answer["skip"]?.int ?? 0).prefix(answer["count"]?.int ?? 0))
        for one in answer["changed"]?.array?.compactMap(\.array) ?? [] {
            let place = one[0].int ?? 0
            var turn = one[1]
            if one.count == 3, case .object(var fields) = turns[place], let from = one[2].int {
                let kept = String(decoding: Array((fields["text"]?.string ?? "").utf16.prefix(from)), as: UTF16.self)
                fields["text"] = .string(kept + (turn.string ?? ""))
                turn = .object(fields)
            }
            if place < turns.count { turns[place] = turn } else { turns.append(turn) }
        }
        return turns
    }
}

private func append(_ line: String, to file: URL) throws {
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data((line + "\n").utf8))
}

/// A Claude Code that says and writes down what the test does, in a chat that a paired phone shows.
struct TellingClaude {
    let f: PairedChat, page: PhonePage, file = tmp().appending(path: UUID().uuidString + ".jsonl")

    init() async throws {
        f = try await PairedChat()
        page = PhonePage(f.w.d.sessions.phone, f.id)
        try Data().write(to: file)
        try live.state.withLock { $0.startedUp = true }   // its start has the chat read again
    }
    var live: LiveSession { get throws { try #require(f.w.d.sessions.existing(f.id)) } }

    func turn(_ event: String) async throws {
        let hook = event == "working" ? "UserPromptSubmit" : "Stop", live = try live
        _ = try await f.w.c.call(SessionHook(id: f.id, event: event, transcript: file.path, hookName: hook))
        try await waitFor(10) { live.snapshot.status.rawValue == event }   // its answer comes before that
    }
    func say(_ message: String, _ index: Int, _ text: String) async throws {
        var hook = SessionHook(id: f.id, event: "saying", hookName: "MessageDisplay")
        hook.words = .init(message: message, index: index, text: text)
        _ = try await f.w.c.call(hook)
    }
    func asked(_ words: String) throws {
        let line = #"{"type":"user","timestamp":"2026-12-29T10:00:00.000Z","message":{"content":"\#(words)"}}"#
        try append(line, to: file)
    }
    func wrote(_ words: String) throws { try wrote(part: #"{"type":"text","text":"\#(words)"}"#) }
    /// It ran a command, and heard meanwhile what the user sent it.
    func ran(hearing words: String) throws {
        try wrote(part: #"{"type":"tool_use","id":"t","name":"Bash","input":{"command":"make"}}"#)
        let result = #"{"content":[{"type":"tool_result","tool_use_id":"t","content":"ok"}]}"#
        try append(#"{"type":"user","timestamp":"2026-12-29T10:00:01.000Z","message":\#(result)}"#, to: file)
        let sent = #"{"type":"queued_command","commandMode":"prompt","prompt":"\#(words)","origin":{"kind":"human"}}"#
        try append(#"{"type":"attachment","timestamp":"2026-12-29T10:00:02.000Z","attachment":\#(sent)}"#, to: file)
    }
    private func wrote(part: String) throws {
        try append(#"{"type":"assistant","message":{"content":[\#(part)]}}"#, to: file)
    }
    /// Its status is as old as this.
    func passes(_ seconds: TimeInterval) throws {
        try live.state.withLock { $0.record.statusAt = Date(timeIntervalSinceNow: -seconds) }
    }
}

/// A phone with the chat open gets the words as they are written, each time only what is new, and has them once when
/// the file has them too. It is told to ask again until a little after the turn's end.
@Test func aPhoneShowsWhatItsAgentIsWriting() async throws {
    let claude = try await TellingClaude(), page = claude.page
    defer { claude.f.w.d.stop() }
    try claude.asked("Why?")
    try await claude.turn("working")
    #expect(try await page.shows(["Why?"]))
    // Its marks that aren't whole yet are closed.
    try await claude.say("a", 0, "The **loop")
    #expect(try await page.shows(["Why?", "The **loop**"]))
    try await claude.say("a", 1, "** ends early.")
    #expect(try await page.shows(["Why?", "The **loop** ends early."]))
    #expect(page.answer["changed"] == .array([.array([1, " ends early.", 12])]))
    #expect(page.answer["live"]?.bool == true)

    // The file has the message, and the next one goes on under it.
    try claude.wrote("The **loop** ends early.")
    try await claude.say("b", 0, "Now")
    #expect(try await page.shows(["Why?", "The **loop** ends early.\n\nNow"]))
    // None of what the file has shows twice, also when the user sent something meanwhile.
    try claude.wrote("Now the tests.")
    try claude.ran(hearing: "Quickly")
    try await claude.say("b", 1, " the tests.")
    try await claude.say("c", 0, "They pass.")
    let all = ["Why?", "The **loop** ends early.\n\nNow the tests.", "Ran 1 command", "Quickly", "They pass."]
    #expect(try await page.shows(all))

    // The finished turn takes the words' place, and changes nothing.
    try claude.wrote("They pass.")
    try await claude.turn("done")
    try await page.ask()
    #expect(page.shown == all && page.answer["live"]?.bool == true)
    try claude.passes(11)
    try await page.ask(wait: 60)
    #expect(page.answer["same"]?.bool == true && page.answer["live"] == nil)
    #expect(page.shown == all && page.wholes == 1)
    // Nor do they stand again under a command that Claude Code answers itself.
    try claude.asked("<command-name>/compact</command-name><command-args>Keep it</command-args>")
    #expect(try await page.shows(all + ["/compact Keep it"]))
}

/// Nothing new: an answer comes after a while and says so. There are three a second at most.
@Test func aPhoneWaitsForWhatIsNew() async throws {
    let claude = try await TellingClaude(), page = claude.page, clock = ContinuousClock()
    defer { claude.f.w.d.stop() }
    try await claude.turn("working")
    try claude.passes(60)
    try await page.ask()
    #expect(page.answer["turns"]?.array?.isEmpty == true && page.answer["live"]?.bool == true, "no message yet")
    let waited = try await clock.measure { try await page.ask(wait: 1) }
    #expect(page.answer["same"]?.bool == true && page.answer["live"]?.bool == true && waited >= .seconds(1))
    try await claude.say("a", 0, "Hi")
    let next = try await clock.measure { try await page.ask(wait: 60) }
    #expect(page.shown == ["Hi"] && next >= .milliseconds(300) && next < .seconds(30))
}

/// A page from before is answered as ever, with what is finished. One that takes the words has the agent with the
/// whole conversation and not with what changed. A phone that was removed while it waited gets nothing.
@Test func aPhoneGetsWhatItsPageTakes() async throws {
    let claude = try await TellingClaude(), f = claude.f, page = claude.page
    defer { f.w.d.stop() }
    try claude.asked("Why?")
    try await claude.turn("working")
    try await claude.say("a", 0, "The loop.")
    #expect(try await page.shows(["Why?", "The loop."]))
    let old = try await f.shown()
    #expect(old?["turns"]?.array?.count == 1 && old?["live"] == nil && old?["id"]?.string == f.id)
    let whole = try await f.read(.object(["live": true])).body
    #expect(whole?["turns"]?.array == page.turns && whole?["id"]?.string == f.id)
    try await claude.say("a", 1, " It ends early.")
    let more = try await f.read(.object(["live": true, "seen": whole?["conversation"] ?? .null])).body
    #expect(more?["changed"] == .array([.array([1, " It ends early.", 9])]) && more?["id"] == nil)
    // Another phone shows less yet, and lacks as much.
    try await page.ask()
    #expect(page.shown == ["Why?", "The loop. It ends early."] && page.wholes == 1)

    let phone = f.phone, (bridge, id) = (page.bridge, f.id), began = Date()
    let number = Double(Int64(began.timeIntervalSince1970 * 1000) * 4096)
    let sent = JSONValue.object(["live": true, "seen": more?["conversation"] ?? .null])
    async let waiting = phone.ask("GET", "agents/\(id)", sent, n: number)
    try await waitFor { await bridge.chats[id].map { $0.asked > began } == true }
    #expect(try await f.w.c.call(PhoneUnpair(device: phone.device)).phones.isEmpty)
    try await claude.say("a", 2, " Fixed.")
    let gone = try await waiting
    #expect(gone.status == 401 && gone.body?["changed"] == nil)
}

/// What is read off a screen shows until the file has it. The next message isn't followed by the last turn's words,
/// which stay on the screen until its own turn begins.
@Test func aPhoneShowsWhatItsAgentDraws() async throws {
    let id = UUID().uuidString.lowercased(), home = tmp(), folder = home.appending(path: "2026/12/29")
    let agent = try await DrawingAgent(Session.codexAgent, args: ["resume", id])
    defer { agent.w.d.stop() }
    agent.w.d.agentUsage.conversations.homes.withLock { $0 = (tmp(), home) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "rollout-2026-12-29T10-00-00-\(id).jsonl")
    try Data().write(to: file)
    func write(_ words: String, by role: String) throws {
        let message = #"{"type":"message","role":"\#(role)","content":[{"text":"\#(words)"}]}"#
        try append(#"{"type":"response_item","payload":\#(message)}"#, to: file)
    }
    func draw(_ words: String) async throws {
        try await agent.print(
            DrawingAgent.begin + "\u{1B}[2m• \u{1B}[0m" + words + "\r\n\r\n› Ask Codex to do anything\u{1B}[?2026l")
    }
    let page = PhonePage(agent.w.d.sessions.phone, agent.id)
    try await agent.turn("working")
    try write("Fix the queue", by: "user")
    #expect(try await page.shows(["Fix the queue"]))
    try await draw("I read the queue")
    #expect(try await page.shows(["Fix the queue", "I read the queue"]))
    try await draw("I read the queue and its tests.")
    #expect(try await page.shows(["Fix the queue", "I read the queue and its tests."]))
    let first = "I read the queue and `its` tests."
    try write(first, by: "assistant")
    #expect(try await page.shows(["Fix the queue", first]))
    try await draw("Two of them pass now")
    #expect(try await page.shows(["Fix the queue", first + "\n\nTwo of them pass now"]))
    // Once the turn is over the file has all of it, in whatever words.
    try write("Both of the tests pass now.", by: "assistant")
    try await agent.turn("done")
    let answered = ["Fix the queue", first + "\n\nBoth of the tests pass now."]
    #expect(try await page.shows(answered))
    try write("Go on", by: "user")
    try await waitFor(10) {
        try await page.ask()
        return page.shown.contains("Go on")
    }
    #expect(page.shown == answered + ["Go on"])
    try await page.ask()
    #expect(page.shown == answered + ["Go on"])
}

/// A message that the agent took back as the user stopped it goes, though its file keeps it.
@Test func aMessageTakenBackGoesFromThePhone() async throws {
    let claude = try await TellingClaude()
    defer { claude.f.w.d.stop() }
    try claude.asked("Why?")
    try await claude.turn("working")
    #expect(try await claude.page.shows(["Why?"]))
    try claude.live.state.withLock { $0.kept.takenBack = DateInterval(start: .distantPast, end: .distantFuture) }
    #expect(try await claude.page.shows([]))
}

/// Only a chat that runs, of an agent whose conversations Kelp reads, is waited for. Of those the last four are kept.
@Test func phonesFollowTheLastChatsTheyRead() async throws {
    let w = try await world(
        agents: ["claude", "aider"].map {
            .init(id: $0, name: $0, command: "/bin/sh", args: ["-c", "exec sleep 60"])
        })
    defer { w.d.stop() }
    let workspace = try await firstWorkspace(w).id
    let other = try await w.c.call(SessionCreate(worktreeId: workspace, agent: "aider")).id, bridge = w.d.sessions.phone
    #expect(await bridge.liveFields(of: other, seen: nil) == nil)
    #expect(await bridge.liveFields(of: "gone", seen: nil) == nil)
    var ids: [String] = []
    for _ in 0..<5 {
        ids.append(try await w.c.call(SessionCreate(worktreeId: workspace, agent: "claude")).id)
        #expect(await bridge.liveFields(of: ids[ids.count - 1], seen: nil) != nil)
    }
    #expect(await Set(bridge.chats.keys) == Set(ids.suffix(4)))
}

private func said(_ text: String) -> JSONValue { .object(["role": "agent", "text": .string(text)]) }

/// What a page lacks, by what it shows: words that go on come alone, from their place as a page counts it.
@Test(
    arguments: [
        (["One", "Two"], ["One", "Two"], 0, []),
        (["One", "Two"], ["One", "Two goes on"], 0, [[1, " goes on", 3]]),
        (["One", "Two **is**"], ["One", "Two **is it**", "Three"], 0, [[1, " it**", 8], [2, said("Three")]]),
        // It counts in UTF-16, where the hand is two, and so is its color.
        (["👍"], ["👍🏽 yes"], 0, [[0, "🏽 yes", 2]]),
        // The oldest are sent no more.
        (["One", "Two", "Three"], ["Two", "Three", "Four"], 1, [[2, said("Four")]]),
        // The user took a message back, and a new turn begins.
        (["One", "Two"], ["One"], 0, []),
        ([], ["One"], 0, [[0, said("One")]])
    ] as [([String], [String], Int, [[JSONValue]])])
func aPhoneGetsWhatItLacks(before: [String], now: [String], skip: Int, changed: [[JSONValue]]) {
    let known = before.map(said), turns = now.map(said)
    let answer = PhoneBridge.changes(from: known, to: turns)
    #expect(answer == ["skip": .int(skip), "count": .int(now.count), "changed": .array(changed.map(JSONValue.array))])
    #expect(PhonePage.taking(answer, known) == turns)
}

/// A turn that differs in more than its words comes whole.
@Test func aPhoneGetsAnotherTurnWhole() {
    func run(_ text: String, _ step: String) -> JSONValue {
        .object(["role": "did", "text": .string(text), "steps": .array([.object(["detail": .string(step)])])])
    }
    let before = run("Ran 1 command", "make")
    for now in [run("Ran 1 command", "make all"), run("Ran 2 commands", "make"), said("Done")] {
        let answer = PhoneBridge.changes(from: [before], to: [now])
        #expect(PhonePage.taking(answer, [before]) == [now])
    }
}
