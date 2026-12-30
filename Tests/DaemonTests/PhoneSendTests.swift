import Agents
import Core
import Foundation
import Testing

@testable import Daemon

// What a phone sends to an agent: words held while it works, answers to several questions, a photo's name.

/// A phone paired with a Mac whose Claude Code is `claude`, else a `cat`, which prints back what is typed into it, after
/// a line that stands for the first screen. With `branch` the chat works in a workspace of its own on it, at `folder`.
final class PairedChat {
    let w: World, id: String, phone: Phone, folder: String
    private var n: Double
    init(branch: String? = nil, claude: AgentManifest? = nil) async throws {
        w = try await world(agents: [
            claude
                ?? AgentManifest(
                    id: "claude", name: "Claude Code", command: "/bin/zsh", args: ["-c", "echo ready; cat"])
        ])
        _ = try await w.c.call(SettingsSet(key: SettingKeys.phoneRelay.key, value: .string("http://127.0.0.1:9/")))
        let client = w.c
        #expect(try await waitFor { try await client.call(PhoneStatus()).relay != nil })
        let link = try #require(try await w.c.call(PhonePair()).link)
        n = Double(Int64(Date().timeIntervalSince1970 * 1000) * 4096)
        let invitation = Phone(
            bridge: w.d.sessions.phone, key: try key(String(try #require(link.split(separator: ".").last))))
        phone = try await invitation.paired("Phone", n: n)
        if let branch {
            let made = try await workspace(w, branch)
            folder = made.path
            id = try await w.c.call(SessionCreate(worktreeId: made.id, agent: "claude")).id
        } else {
            folder = w.root.path
            id = try await w.c.call(SessionCreate(cwd: folder, agent: "claude")).id
        }
    }
    func post(_ what: String, _ body: JSONValue) async throws -> PhoneBridge.Reply {
        n += 1
        return try await phone.ask("POST", "agents/\(id)/\(what)", body, n: n)
    }
    func get(_ what: String, _ body: JSONValue? = nil) async throws -> PhoneBridge.Reply {
        n += 1
        return try await phone.ask("GET", "agents/\(id)/\(what)", body, n: n)
    }
    func shown() async throws -> JSONValue? { try await read().body }
    func read(_ sent: JSONValue? = nil) async throws -> PhoneBridge.Reply {
        n += 1
        return try await phone.ask("GET", "agents/\(id)", sent, n: n)
    }
    func held() async throws -> [String]? { try await w.c.call(SessionList()).first { $0.id == id }?.next }
    func say(_ state: String) async throws {
        _ = try await w.c.call(SessionReport(id: id, state: state))
        let (client, id) = (w.c, id)
        #expect(
            try await waitFor {
                try await client.call(SessionList()).first { $0.id == id }?.status.rawValue == state
            })
    }
    func screen(has words: String) async throws -> Bool {
        let (client, id) = (w.c, id)
        return try await waitFor(10) { try await client.call(SessionRead(id: id)).contains(words) }
    }
}

/// Words sent to a working agent wait for its turn to end and show on the phone; it takes one back, or sends one now.
@Test func aPhonesWordsWaitWhileTheAgentWorks() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    try await f.say("working")
    // A photo's path isn't a command.
    let photo = "/var/T/kelp-0A1B2C3D.jpg Look"
    #expect(try await f.post("reply", .object(["text": .string(photo)])).status == 204)
    #expect(try await f.held() == [photo])
    #expect(try await f.post("next", .object(["text": .string(photo)])).body?["ok"] == .bool(true))
    for words in ["first words", "second words"] {
        #expect(try await f.post("reply", .object(["text": .string(words)])).status == 204)
    }
    #expect(try await f.held() == ["first words", "second words"])
    #expect(try await f.shown()?["next"] == .array(["first words", "second words"]))
    #expect(try await f.post("next", .object(["text": "first words"])).body?["ok"] == .bool(true))
    #expect(try await f.post("next", .object(["text": "first words"])).body?["ok"] == .bool(false), "taken already")
    #expect(try await f.held() == ["second words"])
    #expect(try await f.post("next", .object(["text": "second words", "now": .bool(true)])).body?["ok"] == .bool(true))
    #expect(try await f.held() == nil)
    #expect(try await f.screen(has: "second words"))
}

/// A slash command isn't held, and neither are words for an agent that isn't working.
@Test(arguments: [("working", "/compact"), ("done", "go on")])
func aPhonesWordsGoInAtOnce(state: String, words: String) async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    try await f.say(state)
    #expect(try await f.post("reply", .object(["text": .string(words)])).status == 204)
    #expect(try await f.held() == nil)
    #expect(try await f.screen(has: words))
}

/// A phone sees every question of a dialog with what each option means, and answers them all at once.
@Test func aPhoneAnswersSeveralQuestions() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let (c, id) = (f.w.c, f.id)
    func question(_ words: String, several: Bool) -> JSONValue {
        .object([
            "question": .string(words), "multiSelect": .bool(several),
            "options": .array([
                .object(["label": "Yes", "description": "Do it"]), .object(["label": "No"])
            ])
        ])
    }
    _ = try await c.call(
        "session.hook",
        .object([
            "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
            "notification": .object([
                "notification_type": "permission_request", "tool_name": "AskUserQuestion",
                "tool_input": .object([
                    "questions": .array([question("A?", several: false), question("B?", several: true)])
                ])
            ])
        ]))
    let waiting = Task { try await c.call(SessionPermissionWait(id: id)) }
    let permissions = f.w.d.sessions.permissions
    #expect(try await waitFor(5) { permissions.waits.withLock { $0[id] != nil } })
    let ask = try await f.shown()?["ask"]
    #expect(ask?["kind"] == "question")
    let asked = ask?["questions"]?.array
    #expect(asked?.map { $0["question"]?.string } == ["A?", "B?"])
    #expect(asked?.map { $0["several"]?.bool } == [false, true])
    #expect(asked?.first?["options"]?.array?.first == .object(["label": "Yes", "about": "Do it"]))

    func answer(_ answers: [String: JSONValue]) async throws -> JSONValue? {
        try await f.post("answer", .object(["answers": .object(answers)])).body?["ok"]
    }
    #expect(try await answer(["A?": .array(["Yes"])]) == .bool(false), "one is missing")
    #expect(try await answer(["A?": .array(["Yes"]), "B?": .array(["Yes", "No"])]) == .bool(true))
    let given = try JSONDecoder().decode([String: String].self, from: Data(try #require(try await waiting.value).utf8))
    #expect(given["A?"] == "Yes" && given["B?"]?.contains("No") == true)
}

/// Words typed to one question answer it, though it has answers to pick.
@Test func wordsFromAPhoneAnswerTheQuestion() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let (c, id) = (f.w.c, f.id)
    let question = JSONValue.object(["question": "A?", "options": .array([.object(["label": "Yes"])])])
    _ = try await c.call(
        "session.hook",
        .object([
            "id": .string(id), "event": "waiting", "hook_event_name": "PermissionRequest",
            "notification": .object([
                "notification_type": "permission_request", "tool_name": "AskUserQuestion",
                "tool_input": .object(["questions": .array([question])])
            ])
        ]))
    let waiting = Task { try await c.call(SessionPermissionWait(id: id)) }
    let permissions = f.w.d.sessions.permissions
    #expect(try await waitFor(5) { permissions.waits.withLock { $0[id] != nil } })
    #expect(try await f.post("reply", .object(["text": "neither"])).status == 204)
    try #require(permissions.waits.withLock { $0[id] == nil })   // else its hook waits for minutes
    #expect(try await waiting.value == #"{"A?":"neither"}"#)
}

/// A single question's options come with what each means, and the digit the agent's own menu has for it.
@Test func aPhoneSeesWhatEachChoiceMeans() {
    var s = Session(cwd: "/", command: "claude", agent: "claude", status: .waiting, summary: "Which one?")
    s.choices = ["Pagefind", "Algolia"]
    (s.choiceNotes, s.choiceKeys) = (["In the browser", ""], ["2", "3"])
    let ask = PhoneAgent.from(s, name: "", project: "", workspace: "")["ask"]
    #expect(ask?["notes"] == .array(["In the browser", ""]) && ask?["keys"] == .array(["2", "3"]))
}

/// Where only the agent's terminal takes an answer, the page has no Allow and Deny, whatever the question's words are,
/// and its field says that words are a message.
@Test(
    arguments: [
        ("Codex asks: touch allow.txt", "", nil, "question", true), ("Allow touch a.txt?", "1", nil, "permission", nil),
        ("What is it called?", "1", [], "question", nil), ("Which one?", "1", ["A", "B"], "question", nil)
    ] as [(String, String, [String]?, String, Bool?)])
func aPhoneSeesWhatOnlyTheTerminalAnswers(
    asks: String, id: String, choices: [String]?, kind: String, elsewhere: Bool?
) {
    var s = Session(cwd: "/", command: "codex", agent: "codex", status: .waiting, summary: asks)
    (s.questionId, s.choices) = (id, choices)
    let ask = PhoneAgent.from(s, name: "", project: "", workspace: "")["ask"]
    #expect(ask?["kind"]?.string == kind && ask?["elsewhere"]?.bool == elsewhere)
}

/// A photo that goes with your words is saved and named, and nothing is typed into the agent for it.
@Test func aPhotoThatWaitsForYourWordsIsOnlyNamed() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let photo = Data([0xFF, 0xD8, 0xFF, 0x01])
    let reply = try await f.post(
        "photo",
        .object([
            "upload": "a", "part": .int(0), "parts": .int(1), "data": .string(photo.base64URL), "keep": .bool(true)
        ]))
    let name = try #require(reply.body?["name"]?.string)
    #expect(name.hasPrefix("@/") && FileManager.default.contents(atPath: String(name.dropFirst())) == photo)
    #expect(try await f.post("reply", .object(["text": "look"])).status == 204)
    #expect(try await f.screen(has: "look"))
    #expect(try await !f.w.c.call(SessionRead(id: f.id)).contains(".jpg"))
}
