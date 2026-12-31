import AgentData
import Core
import Foundation
import TestSupport
import Testing

@testable import Agents
@testable import Daemon

// Stopping a turn with the agent's own keys (`session.stop`), and a message the agent took back for it.

private struct Chat {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, live: LiveSession, agent: FieldAgent
    /// `keys` are those Kelp presses, and `ends` those the agent takes.
    init(
        _ gives: AgentManifest.GivesBack?, as name: String = "asker", keys: [String] = ["\u{1B}"],
        ends: [String]? = nil, mark: String = ">", queue: FieldAgent.Queue? = nil, after: String = "idle"
    ) async throws {
        agent = FieldAgent(stops: ends ?? keys, givesBack: gives != nil, mark: mark, queue: queue, after: after)
        let manifest = AgentManifest(
            id: name, name: "Asker", command: "/bin/bash", args: agent.args, env: agent.env, stopKeys: keys,
            givesBack: gives)
        w = try daemon(agents: [manifest])
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: manifest.id)).id
        live = try #require(w.d.sessions.existing(id))
        try await waitFor(20) { [live] in live.startedUp }
    }
    func say(_ text: String) async throws {
        let count = agent.lines.count
        _ = try await w.c.call(SessionSend(id: id, text: text, enter: true))
        #expect(try await waitFor { agent.lines.count > count && live.snapshot.status == .working })
    }
    func stop(takes: Bool = true) async throws -> String? { try await w.c.call(SessionStop(id: id, takes: takes)) }
}

/// A message the agent puts back into its field when it is stopped leaves the field, so the next one goes alone. It
/// comes back only when the conversation is without it. "*" is Qwen Code's field when it asks nothing (YOLO).
@Test(
    arguments: [(.taken, ">", "fix the queue"), (.copied, ">", nil), (.copied, "*", nil), (nil, ">", nil)]
        as [(AgentManifest.GivesBack?, String, String?)])
func theNextMessageGoesAloneAfterAStop(_ gives: AgentManifest.GivesBack?, mark: String, back: String?) async throws {
    let chat = try await Chat(gives, mark: mark)
    defer { chat.w.d.stop() }
    try await chat.say("fix the queue")
    let sent = Date()
    #expect(try await chat.stop() == back)
    #expect(chat.live.tookBack(sent) == (back != nil) && !chat.live.tookBack(Date()))
    #expect(try await waitFor { chat.live.snapshot.status == .idle })
    try await chat.say("only its name")
    #expect(chat.agent.lines == ["fix the queue", "only its name"])
}

/// Claude Code says that it works as long as an agent it started does. Stopped before its first word it says nowhere
/// that it was, but for the message in its field again. The next one goes in at once then, and what waited stays.
@Test func aMessageTakenBackEndsTheTurnBesideItsAgent() async throws {
    let chat = try await Chat(.taken, as: "claude", after: "working")
    defer { chat.w.d.stop() }
    try await chat.say("fix the queue")
    _ = chat.live.subagent("a", kind: "", task: "Look at the tests")
    _ = try await chat.w.c.call(SessionNext(id: chat.id, add: "and its links"))
    #expect(try await chat.stop() == "fix the queue")
    #expect(chat.live.snapshot.answeredAtWork && chat.live.snapshot.nextHeld == 1)
    try await chat.say("only its name")
    #expect(chat.agent.lines == ["fix the queue", "only its name"])
}

/// The words come back to who stopped it, here to a phone, and the chat is without them on every screen. Stopped where
/// nobody takes them, as when its tab closes, the chat still has them.
@Test(arguments: [true, false]) func aMessageTakenBackLeavesTheChat(taken: Bool) async throws {
    let agent = FieldAgent(), projects = tmp()
    let f = try await PairedChat(
        claude: AgentManifest(
            id: "claude", name: "Claude Code", command: "/bin/bash", args: agent.args, env: agent.env,
            sessionIdFlag: "--session-id", transcript: .claude, givesBack: .taken))
    defer { f.w.d.stop() }
    f.w.d.agentUsage.conversations.homes.withLock { $0 = (projects, tmp()) }
    func texts() async throws -> [[String]] {
        let phone = try await f.shown()?["turns"]?.array?.compactMap { $0["text"]?.string }
        return [phone ?? [], try await f.w.c.call(SessionConversation(id: f.id))?.turns.map(\.text) ?? []]
    }
    let live = try #require(f.w.d.sessions.existing(f.id))
    #expect(try await waitFor(20) { live.startedUp })
    #expect(try await f.post("reply", .object(["text": "fix the queue"])).status == 204)
    #expect(try await waitFor { live.snapshot.status == .working })
    let conversation = live.snapshot.argv.last { UUID(uuidString: $0) != nil } ?? ""
    let folder = ClaudeHistory.folder(cwd: f.folder, root: projects)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let at = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    try #"{"type":"user","uuid":"u","timestamp":"\#(at)","message":{"content":"fix the queue"}}"#.write(
        to: folder.appendingPathComponent(conversation + ".jsonl"), atomically: true, encoding: .utf8)
    #expect(try await texts() == [["fix the queue"], ["fix the queue"]])

    if taken {
        let reply = try await f.post("stop", .object([:]))
        #expect(reply.status == 200 && reply.body == .object(["text": "fix the queue"]))
        #expect(try await f.post("stop", .object([:])).status == 204, "it rests")
    } else {
        _ = try await f.w.c.call(SessionStop(id: f.id))
    }
    #expect(try await texts() == (taken ? [[], []] : [["fix the queue"], ["fix the queue"]]))
    #expect(try await f.post("reply", .object(["text": "only its name"])).status == 204)
    #expect(try await waitFor { agent.lines == ["fix the queue", "only its name"] })
}

/// The keys are the agent's own, one after another: ⌃C, or Esc twice, which read together are another key. fx works on
/// after one Esc, and Hermes after any.
@Test(arguments: [("claude", ["\u{1B}"]), ("fx", ["\u{1B}", "\u{1B}"]), ("hermes", ["\u{3}"])])
func aTurnStopsByTheAgentsOwnKeys(agent: String, keys: [String]) async throws {
    let preset = try #require(AgentManifest.presets.first { $0.id == agent })
    let chat = try await Chat(nil, keys: preset.stopKeys, ends: keys)
    defer { chat.w.d.stop() }
    #expect(try await chat.stop() == nil)   // at rest ⌃C would be on its way to quit it
    try await chat.say("fix the queue")
    chat.live.state.withLock { $0.kept.draftWaiting = true }
    let from = Date()
    async let once = chat.stop(), twice = chat.stop()   // a double click
    #expect(try await (once, twice) == (nil, nil))
    #expect(chat.live.state.withLock { $0.kept.draftWaiting }, "text in its field is there still")
    #expect(try await waitFor { chat.live.snapshot.status == .idle })
    #expect(chat.agent.keys == keys.map { $0 == "\u{3}" ? #"$'\003'"# : #"$'\E'"# })
    #expect(keys.count == 1 || Date().timeIntervalSince(from) >= 0.15)
}

/// Crush keeps what is sent as it works for its next step, and the first Esc of a stop only drops that: the turn takes
/// one more, and the words come back in their order, with what was typed in its terminal. Those it has just begun are
/// in its conversation, and two Escs stop it.
@Test(
    arguments: [(1, .dropped), (3, .dropped), (1, .begun), (0, .dropped)] as [(Int, FieldAgent.Queue)])
func whatCrushKeptForLaterComesBack(count: Int, queue: FieldAgent.Queue) async throws {
    let chat = try await Chat(nil, as: "crush", keys: ["\u{1B}", "\u{1B}"], queue: queue)
    defer { chat.w.d.stop() }
    try await chat.say("fix the queue")
    let kept = Array(["its name", "typed there", "and its links"].prefix(count))
    for text in kept {
        if text == "typed there" { chat.live.userInput(Data("\(text)\r".utf8)) } else { try await chat.say(text) }
        #expect(try await waitFor { chat.agent.lines.last == text })
    }
    let isDropped = count > 0 && queue == .dropped
    #expect(try await chat.stop() == (isDropped ? kept.joined(separator: "\n") : nil))
    #expect(try await waitFor { chat.live.snapshot.status == .idle })
    #expect(chat.agent.keys.count == (isDropped ? 3 : 2))
    try await chat.say("only its name")
    #expect(chat.agent.lines == ["fix the queue"] + kept + ["only its name"])
}

/// OpenCode's own keys end its turn only, so one more ends the agents it left at work: Kelp's plugin in it hears that
/// one. It is no text in the field, so the next message goes.
@Test(arguments: [true, false]) func aStopOfOpenCodeEndsItsAgentsToo(atWork: Bool) async throws {
    let chat = try await Chat(nil, as: "opencode", keys: ["\u{1B}", "\u{1B}"])
    defer { chat.w.d.stop() }
    try await chat.say("fix the queue")
    if atWork { _ = chat.live.subagent("b", kind: "general", task: "Look at the tests") }
    #expect(try await chat.stop() == nil)
    #expect(try await waitFor { chat.live.snapshot.status == .idle })
    try await chat.say("only its name")
    // The agent here knows no such key and takes all of it but the Esc for text.
    #expect(chat.agent.lines.last == (atWork ? "[34~" : "") + "only its name")
}

/// Once the turn is over, no key of Codex's or Kilo's ends the agents that go on: Esc would lead Codex back into what
/// was said.
@Test(arguments: ["codex", "kilo"]) func onlyTheAgentStopsWhatItStarted(agent: String) async throws {
    let chat = try await Chat(nil, as: agent)
    defer { chat.w.d.stop() }
    try await chat.say("fix the queue")
    _ = chat.live.subagent("b", kind: "general", task: "Look at the tests")
    _ = try await chat.w.c.call(SessionHook(id: chat.id, event: "done", hookName: "Stop"))
    await #expect(throws: RPCError.refused("Only Asker can stop the agents it started: ask it to.")) {
        try await chat.stop()
    }
    chat.live.stopClosing()
    _ = chat.live.subagent("b", kind: nil, task: nil)
    #expect(try await chat.stop() == nil)
    #expect(try await waitFor(20) { chat.live.snapshot.status == .done })
    #expect(chat.agent.keys.isEmpty)
}

/// Grok asks whether the agents it started stop too, unless its settings say so. Its turn goes on until it is told, and
/// what is typed then is lost. Once the turn is over and only they work, its key would be on its way to quit it.
@Test(arguments: ["asked", "set", "alone", "over"]) func aStopOfGrokEndsItsAgentsToo(_ when: String) async throws {
    let script = #"""
        use MIME::Base64; $| = 1; system('stty raw -echo'); my ($line, $works, $asks, $keys, $when) = ('', 0, 0, 0, $ARGV[0]);
        my $agent = 'id=s0/01a2c5606d4277819b09026425c1c743';
        sub says { print "\e]7501;state=$_[0]:app=grok\a" }
        sub rests { $works = $asks = 0; says "clear:$agent"; says 'idle' }
        print 'ready'; says 'idle';
        while (sysread(STDIN, my $key, 1)) {
            if ($asks) { if ($key eq '1') { print "\e[2J\e[H"; rests } }
            elsif ($key eq "\x03") {
                $keys++; print "stopped $keys;";
                if ($works && $when eq 'asked') {
                    $asks = 1; print "\r\n Stop them?\r\n\r\n  1 (○) Stop running\r\n  2 (●) Continue to run"
                } else { rests }
            } elsif ($key eq "\r") {
                print "heard $line;"; ($works, $line) = (1, ''); says 'working';
                says "working:$agent:title=" . encode_base64('Look at the tests', '') if $when ne 'alone';
                says 'working:msg=' . encode_base64('1 subagent still running', '') if $when eq 'over';
            } else { $line .= $key }
        }
        """#
    let w = try daemon(agents: [
        AgentManifest(
            id: "grok", name: "Grok", command: "/usr/bin/perl", args: ["-e", script, when], stopKeys: ["\u{3}"])
    ])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "grok")).id
    let live = try #require(w.d.sessions.existing(id))
    #expect(try await waitFor(30) { live.startedUp })
    func hears(_ words: String) async throws -> Bool {
        _ = try await w.c.call(SessionSend(id: id, text: words, enter: true))
        return try await waitFor(10) { try await w.c.call(SessionRead(id: id)).contains("heard \(words);") }
    }
    #expect(try await hears("fix the queue"))
    // The id its files have.
    let agents = when == "alone" ? [] : ["01a2c560-6d42-7781-9b09-026425c1c743"]
    #expect(try await waitFor { live.snapshot.runningSubagents.map(\.id) == agents })
    if when == "over" {
        #expect(try await waitFor { live.snapshot.summary == "1 subagent still running" })
        await #expect(throws: RPCError.refused("Only Grok can stop the agents it started: ask it to.")) {
            try await w.c.call(SessionStop(id: id))
        }
        #expect(try await !w.c.call(SessionRead(id: id)).contains("stopped"))
    } else {
        #expect(try await w.c.call(SessionStop(id: id)) == nil)
        #expect(try await waitFor { live.snapshot.status == .idle && live.snapshot.runningSubagents.isEmpty })
    }
    #expect(try await hears("only its name"))
}

/// What is typed right after a stop isn't read as one key with it. Crush takes what follows an Esc within 50 ms so, as
/// this one does: it loses the Esc and the "/".
@Test func aCommandAfterAStopIsWhole() async throws {
    let script = #"""
        use IO::Select; $| = 1; system('stty raw -echo'); my ($in, $line) = (IO::Select->new(\*STDIN), '');
        sub says { print "\e]7501;state=$_[0]\a" }
        print 'ready'; says 'idle';
        while (sysread(STDIN, my $key, 1)) {
            if ($key eq "\e") { if ($in->can_read(0.05)) { sysread(STDIN, $key, 1) } else { says 'idle' } }
            elsif ($key eq "\r") { print "\r\nheard $line;"; says($line =~ /compact/ ? 'idle' : 'working'); $line = '' }
            else { $line .= $key }
        }
        """#
    let w = try daemon(agents: [
        AgentManifest(id: "crush", name: "Crush", command: "/usr/bin/perl", args: ["-e", script])
    ])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "crush")).id
    let live = try #require(w.d.sessions.existing(id))
    #expect(try await waitFor(30) { live.startedUp })
    func isWhole() async throws -> Bool {
        _ = try await w.c.call(SessionSend(id: id, text: "fix the queue", enter: true))
        try await waitFor { live.snapshot.status == .working }
        _ = try await w.c.call(SessionStop(id: id))
        _ = try await w.c.call(SessionSend(id: id, text: "/compact", enter: true))
        return try await waitFor(3) { try await w.c.call(SessionRead(id: id)).contains("heard /compact;") }
    }
    var wholes = 0
    for _ in 0..<4 where wholes == 0 { wholes += try await isWhole() ? 1 : 0 }   // a busy Mac may have both read late
    #expect(wholes == 1)
}

/// The first key closes what the agent asks, or two of it a question of oh-my-pi's. Before the first prompt it would
/// quit an agent that asks whether to start.
@Test(arguments: [("asker", ["\u{1B}", "\u{1B}"], 1), ("omp", ["\u{1B}"], 2)])
func aStopClosesAQuestionButNotTheOneAtTheStart(agent: String, keys: [String], pressed: Int) async throws {
    let chat = try await Chat(nil, as: agent, keys: keys)
    defer { chat.w.d.stop() }
    chat.live.overrideStatus(.waiting)
    let closes = Array(repeating: #"$'\E'"#, count: pressed)
    for (line, keys) in [("which file?", []), ("the first", closes)] {   // it asks after a question, too
        #expect(try await chat.stop() == nil)
        chat.live.userInput(Data((line + "\r").utf8))   // by when the keys before it came
        #expect(
            try await waitFor {
                chat.agent.lines.last == line
                    && chat.live.state.withLock { $0.detector.reported && $0.waits == line.hasSuffix("?") }
            })
        #expect(chat.agent.keys == keys, "\(line)")
    }
}

/// The user's own stop in the terminal leaves the message in the agent's field, where nothing is typed behind it.
@Test func aMessageLeftInTheFieldIsTextNotSent() async throws {
    let chat = try await Chat(.taken)
    defer { chat.w.d.stop() }
    try await chat.say("fix the queue")
    chat.live.userInput(Data([0x1B]))
    #expect(try await waitFor { chat.live.state.withLock { $0.kept.typing == "fix the queue" && !$0.kept.boxEmpty } })
    await #expect(throws: RPCError.self) {
        _ = try await chat.w.c.call(SessionSend(id: chat.id, text: "only its name", enter: true))
    }
    #expect(chat.agent.lines == ["fix the queue"])
}

/// What stands before the cursor is told from other text in the field: the whole message, the last row of a long one,
/// or the mark for something pasted.
@Test(arguments: [
    ("fix the queue", "fix the queue", true), ("fix the\n  queue ", "queue", true), ("fix the queue", "", false),
    ("fix the queue", "fix", false), ("fix the queue", "the queue now", false),
    ("a\nb\nc\nd", "[Pasted text #2 +3 lines]", true), ("look at it", "look at [Image #1]", true),
    ("see [1]", "[2]", false), ("/p/a.png /p/b.png fix it", "[Image #1] [Image #2] fix it", true),
    ("/p/a.png fix it", "[Image #1] fix that", false), ("a\nb\nc\nd", "📄 #1", true),
    ("/p/a.png fix it", "📷 #1 fix it", true), ("look at it", "look at \u{F03E} #2", true), ("a\nb", "txt #1", true),
    ("fix the queue", "issue #1", false), ("fix the\nqueue", " ::: queue", true), ("fix the queue", "  ┃  ", false),
    ("fix the queue", "☤ ❯ fix the queue", true), ("/p/a.png is dark", "❯ @/p/a.png is dark", true),
    ("/p/a.png /p/b.png fix it", "❯ [Image #1] [Image #2] @/p/b.png fix it", true)
])
func theFieldHoldsTheMessage(_ text: String, row: String, is held: Bool) {
    #expect(LiveSession.ends(text, with: LiveSession.field(row)) == held)
}

/// ⌃C puts nothing into the field either, so a report that waits for an empty one is typed after it.
@Test(arguments: ["\u{1B}", "\u{3}", "\u{1B}[27u", "\u{1B}[99;5u"])
func aStopKeyLeavesTheFieldEmpty(_ key: String) {
    var state = LiveSession.State(
        record: Session(cwd: "/", command: "x"), manifest: AgentManifest(id: "x", name: "x", command: "x"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
    state.kept.boxEmpty = true
    _ = state.noteTyping(Data(key.utf8))
    #expect(state.kept.boxEmpty)
    _ = state.noteTyping(Data("a".utf8))
    #expect(!state.kept.boxEmpty)
}

/// The text before the cursor is read by where the cursor is, not by the last line shown.
@Test(arguments: [
    ("one\r\n\u{276F} two three\u{1B}[6D", "\u{276F} two"), ("\u{276F} привет\r\nfoot\u{1B}[1;9H", "\u{276F} привет"),
    ("\u{276F} 漢字\r\n\r\nfoot\u{1B}[1;7H", "\u{276F} 漢字"), ("", "")
])
func theCursorSaysWhereTheFieldIs(_ printed: String, before: String) throws {
    let read = try Screen.toCursor(of: Data(printed.utf8), cols: 40, rows: 6).last ?? ""
    #expect(read.trimmingCharacters(in: .whitespaces) == before)
}

/// A message that is still in the agent's field a second after its Enter gets one more: the agent made a line break of
/// the first, or took it before it was up, of which its report comes later. None goes there sooner, and none to an
/// empty field, to other words, once somebody pressed a key, or to words that are there though their turn has begun.
@Test(
    arguments: [
        ("codex", #"\r\n  "#, nil, true), ("codex", "", nil, true), ("codex", #"\r\n> "#, nil, false),
        ("codex", #"\r\n> go on"#, nil, false), ("codex", "", "key", false), ("omp", "", "report", true),
        ("omp", #"\e]7501;state=working:app=omp\a"#, nil, false)
    ] as [(String, String, String?, Bool)])
func aMessageLeftInTheFieldGetsItsEnter(agent: String, drawn: String, came: String?, again: Bool) async throws {
    let script = #"""
        use Time::HiRes 'time'; use IO::Select; $| = 1; system('stty raw -echo'); print "\e[?2004hready\r\n> ";
        my ($in, $got, $at, $late) = (IO::Select->new(\*STDIN), 0, 0, \#(came == "report" ? 1 : 0));
        sub says { print "\e7\e[1;1H$_[0]\e8" }
        while (1) {
            if ($at && time - $at > 2.5) { says 'over'; $at = 0 }
            if ($late && $at && time - $at > 1.5) { $late = 0; print "\e]7501;state=idle:app=omp\a" }
            $in->can_read(0.05) or next; sysread(STDIN, my $keys, 1000) or last;
            if ($keys ne "\r") { print $keys; next }
            $got++; $at ||= time;
            if (!$late) { print "\#(drawn)"; says "got$got" }
        }
        """#
    let w = try daemon(agents: [
        AgentManifest(id: agent, name: agent, command: "/usr/bin/perl", args: ["-e", script])
    ])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: agent)).id
    let live = try #require(w.d.sessions.existing(id))
    #expect(try await waitFor(30) { live.startedUp && live.takesPastes })
    func shows(_ text: String) async throws -> Bool { try await w.c.call(SessionRead(id: id)).contains(text) }
    if came == "key" { live.state.withLock { $0.lastInputAt = .distantFuture } }
    _ = try await w.c.call(SessionSend(id: id, text: "fix it"))
    #expect(try await waitFor(20) { try await shows(again ? "got2" : "over") })
    #expect(try await shows("got2") == again)
}
