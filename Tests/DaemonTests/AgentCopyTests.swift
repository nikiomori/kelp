import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

// Copies of a conversation that the agent's own program makes (`AgentCopy`). Stand-ins note what they are started with
// and told, and print what the real programs answered.

private struct StandIn {
    let dir: URL, copier: AgentCopy

    /// `does` is the program, in Perl, run in `dir`, which is the chat's folder too.
    init(_ id: String, _ does: String) throws {
        dir = URL(fileURLWithPath: try #require(Paths.real(tmp().path)))
        let file = dir.appendingPathComponent(id)
        try "#!/usr/bin/perl\n\(does)\n".write(to: file, atomically: true, encoding: .utf8)
        chmod(file.path, 0o755)
        var agent = try #require(AgentManifest.presets.first { $0.id == id })
        agent.command = file.path
        copier = AgentCopy(agent: agent, cwd: dir.path, env: ["PATH": "/usr/bin:/bin"])
    }
    func noted(_ name: String) throws -> String {
        try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
    }
    func put(_ name: String, _ text: String) throws {
        try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    /// Notes what it is started with, and each thing it is told, apart from the next. It answers each with the next of
    /// `answers`, or prints that when it is told nothing.
    static let answering = #"""
        $| = 1; $/ = undef;
        open my $answers, '<', 'answers'; my @answers = split /\x1e/, <$answers>;
        open my $started, '>', 'started'; print $started "$_\n" for @ARGV; close $started;
        open my $told, '>', 'told';
        while (sysread(STDIN, my $line, 65536)) { print $told "$line\x1e"; print shift @answers if @answers }
        print @answers;
        """#
    /// JSON as written in a test, where DIR is the chat's folder.
    func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(
            JSONValue.self, from: Data(text.replacingOccurrences(of: "DIR", with: dir.path).utf8))
    }
}

private let hello =
    #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{}}}"#
private let bare = ["--mode", "rpc", "--no-extensions", "--no-skills", "--offline"]

/// A copy up to the message `before`, or of all of it: each thing the program is told, with what it answers to that.
/// Without any it only prints.
private struct Copied: Sendable, CustomTestStringConvertible {
    let agent: String, before: String?, arguments: [String], told: [(String, answer: String)], copy: String
    var testDescription: String { agent + (before == nil ? ", whole" : "") }

    static let all: [Copied] = [
        .init(
            agent: "pi", before: "m3", arguments: bare + ["--no-mcp", "--session", "chat"],
            told: [
                (
                    #"{"id":"1","type":"fork","entryId":"m3"}"#,
                    #"{"id":"1","type":"response","command":"fork","success":true,"data":{"cancelled":false}}"#
                ),
                (
                    #"{"id":"2","type":"get_state"}"#,
                    #"{"id":"2","type":"response","success":true,"data":{"sessionFile":"/pi/2.jsonl"}}"#
                )
            ], copy: "/pi/2.jsonl"),
        .init(
            agent: "pi", before: nil, arguments: bare + ["--no-mcp", "--session", "chat"],
            told: [
                (#"{"id":"1","type":"clone"}"#, #"{"id":"1","success":true,"data":{"cancelled":false}}"#),
                (#"{"id":"2","type":"get_state"}"#, #"{"id":"2","data":{"sessionFile":"/pi/2.jsonl"}}"#)
            ], copy: "/pi/2.jsonl"),
        .init(
            agent: "omp", before: "m3", arguments: bare + ["--no-lsp", "--no-title", "--fork", "chat"],
            told: [
                (
                    #"{"id":"1","type":"navigate_tree","entryId":"m3"}"#,
                    #"""
                    {"type":"ready"}
                    {"id":"1","type":"response","command":"navigate_tree","success":true,"data":{"cancelled":false}}
                    """#
                ),
                (
                    #"{"id":"2","type":"get_session_stats"}"#,
                    #"""
                    {"type":"session_info_update"}
                    {"id":"2","type":"response","success":true,"data":{"sessionFile":"/omp/2.jsonl"}}
                    """#
                )
            ], copy: "/omp/2.jsonl"),
        .init(
            agent: "omp", before: nil, arguments: bare + ["--no-lsp", "--no-title", "--fork", "chat"],
            told: [(#"{"id":"2","type":"get_session_stats"}"#, #"{"id":"2","data":{"sessionFile":"/omp/2.jsonl"}}"#)],
            copy: "/omp/2.jsonl"),
        .init(
            agent: "opencode", before: "m3",
            arguments: ["api", "--standalone", "POST", "/api/session/chat/fork", "-d", #"{"before":"m3"}"#],
            told: [("", #"{"data":{"id":"ses_2","fork":{"sessionID":"chat"},"title":"Uploads (fork #1)"}}"#)],
            copy: "ses_2"),
        .init(
            agent: "opencode", before: nil,
            arguments: ["api", "--standalone", "POST", "/api/session/chat/fork", "-d", "{}"],
            told: [("", #"{"data":{"id":"ses_2"}}"#)], copy: "ses_2"),
        .init(
            agent: "copilot", before: "m3", arguments: ["--headless", "--no-auto-update", "--stdio"],
            told: [
                (
                    #"{"jsonrpc":"2.0","id":1,"method":"connect","params":{}}"#,
                    #"{"jsonrpc":"2.0","id":1,"result":{"ok":true,"protocolVersion":4}}"#
                ),
                (
                    #"""
                    {"jsonrpc":"2.0","id":2,"method":"sessions.fork",
                    "params":{"sessionId":"chat","toEventId":"m3"}}
                    """#,
                    #"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"copy","name":"Uploads (fork)"}}"#
                )
            ], copy: "copy"),
        .init(
            agent: "copilot", before: nil, arguments: ["--headless", "--no-auto-update", "--stdio"],
            told: [
                (#"{"jsonrpc":"2.0","id":1,"method":"connect","params":{}}"#, #"{"id":1,"result":{"ok":true}}"#),
                (
                    #"{"jsonrpc":"2.0","id":2,"method":"sessions.fork","params":{"sessionId":"chat"}}"#,
                    #"{"id":2,"result":{"sessionId":"copy"}}"#
                )
            ], copy: "copy"),
        .init(   // Grok says which prompt is the last to keep
            agent: "grok", before: "2", arguments: ["agent", "stdio"],
            told: [
                (hello, #"{"id":1,"result":{}}"#),
                (
                    #"""
                    {"jsonrpc":"2.0","id":2,"method":"_x.ai/session/fork","params":{"sourceSessionId":"chat",
                    "sourceCwd":"DIR","newCwd":"DIR","targetPromptIndex":1}}
                    """#, #"{"id":2,"result":{"newSessionId":"copy","updatesCopied":8}}"#
                )
            ], copy: "copy"),
        .init(
            agent: "grok", before: nil, arguments: ["agent", "stdio"],
            told: [
                (hello, #"{"id":1,"result":{}}"#),
                (
                    #"""
                    {"jsonrpc":"2.0","id":2,"method":"_x.ai/session/fork","params":{"sourceSessionId":"chat",
                    "sourceCwd":"DIR","newCwd":"DIR"}}
                    """#, #"{"id":2,"result":{"newSessionId":"copy"}}"#
                )
            ], copy: "copy"),
        .init(   // Qwen Code names the copy itself, and is then told to take it back
            agent: "qwen", before: "chat########2", arguments: ["--acp"],
            told: [
                (hello, #"{"id":1,"result":{}}"#),
                (qwenFork, #"{"id":2,"result":{"modes":{},"sessionId":"copy"}}"#),
                (
                    #"""
                    {"jsonrpc":"2.0","id":3,"method":"rewindSession",
                    "params":{"sessionId":"copy","promptId":"copy########2","rewindFiles":false}}
                    """#,
                    #"""
                    {"jsonrpc":"2.0","id":3,"method":"fs/read_text_file","params":{"path":"/p"}}
                    {"id":3,"result":{"success":true}}
                    """#
                )
            ], copy: "copy"),
        .init(
            agent: "qwen", before: nil, arguments: ["--acp"],
            told: [(hello, #"{"id":1,"result":{}}"#), (qwenFork, #"{"id":2,"result":{"sessionId":"copy"}}"#)],
            copy: "copy")
    ]
    private static let qwenFork =
        #"{"jsonrpc":"2.0","id":2,"method":"session/fork","params":{"sessionId":"chat","cwd":"DIR","mcpServers":[]}}"#
}

/// Each thing is told alone, once the one before is answered: Pi says what it has open before its copy is.
@Test(arguments: Copied.all)
private func anAgentsOwnProgramCopiesItsChat(_ row: Copied) throws {
    let program = try StandIn(row.agent, StandIn.answering), framed = row.agent == "copilot"
    try program.put(
        "answers", row.told.map { framed ? frame($0.answer) : $0.answer + "\n" }.joined(separator: "\u{1E}"))
    #expect(try program.copier.make(of: "chat", before: row.before) == row.copy)
    #expect(try program.noted("started").split(separator: "\n").map(String.init) == row.arguments)
    let told = try program.noted("told").split(separator: "\u{1E}").map(String.init)
    let bodies = told.map { framed ? String($0.split(separator: "\r\n\r\n").last ?? "") : $0 }
    let asked = row.told.map(\.0).filter { !$0.isEmpty }
    #expect(try bodies.map { try program.json($0) } == asked.map { try program.json($0) })
    #expect(!framed || told == bodies.map(frame))
}
private func frame(_ body: String) -> String { "Content-Length: \(body.utf8.count)\r\n\r\n" + body }

/// Kilo's server is started for the copy with a password of its own, asked, and stopped.
@Test func kiloCopiesAChatWhileItsServerRuns() throws {
    let server = #"""
        use IO::Socket::INET; use MIME::Base64; $| = 1;
        open my $out, '>', 'asked'; select((select($out), $| = 1)[0]);
        print $out "@ARGV\n";
        my $s = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0) or die;
        print "kilo server listening on http://127.0.0.1:" . $s->sockport . "\n";
        while (my $c = $s->accept) {
          my ($size, $may) = (0, 0);
          while (my $line = <$c>) {
            print $out $line if $line =~ /^POST/;
            $size = $1 if $line =~ /^Content-Length: (\d+)/i;
            $may = decode_base64($1) eq "kilo:$ENV{KILO_SERVER_PASSWORD}" if $line =~ /^Authorization: Basic (\S+)/i;
            last if $line eq "\r\n";
          }
          read($c, my $body, $size); print $out "$body\n";
          my $said = $may ? '{"id":"ses_2","title":"Uploads (fork #1)"}' : '{"data":{"message":"Unauthorized"}}';
          print $c "HTTP/1.1 200 OK\r\nContent-Length: " . length($said) . "\r\nConnection: close\r\n\r\n$said";
          close $c;
        }
        """#
    for (before, body) in [("m3", #"{"messageID":"m3"}"#), (nil, "{}")] {
        let kilo = try StandIn("kilo", server)
        #expect(try kilo.copier.make(of: "chat", before: before) == "ses_2")
        let asked = try kilo.noted("asked").split(whereSeparator: \.isNewline).map(String.init)
        #expect(asked == ["serve --port 0 --hostname 127.0.0.1", "POST /session/chat/fork HTTP/1.1", body])
    }
}

/// A copy that wasn't made says why in the program's words, and is told no more. The chat's own conversation is never
/// taken for one.
@Test(arguments: [
    (
        "pi", [#"{"id":"1","type":"response","success":false,"error":"Invalid entry ID for forking"}"#], "",
        "Pi couldn't copy the chat. Invalid entry ID for forking"
    ),
    (
        "pi", [#"{"id":"1","success":true}"#, #"{"id":"2","data":{"sessionFile":"/pi/chat.jsonl"}}"#], "",
        "Pi couldn't copy the chat."
    ),
    (
        "grok", [#"{"id":1,"result":{}}"#, #"{"id":2,"error":{"code":-32601,"message":"Method not found"}}"#], "",
        "Grok couldn't copy the chat. Method not found"
    ),
    (
        "qwen",
        [
            #"{"id":1,"result":{}}"#, #"{"id":2,"result":{"sessionId":"copy"}}"#,
            #"{"id":3,"error":{"code":-32602,"message":"Cannot rewind to the requested turn"}}"#
        ], "", "Qwen Code couldn't copy the chat. Cannot rewind to the requested turn"
    ),
    (
        "opencode", [], "error: Unknown command api\nUsage: opencode",
        "OpenCode couldn't copy the chat. Unknown command api"
    ),
    ("crush", [], "", "Crush's chats can't be forked.")
])
func aCopyThatFailsSaysWhy(agent: String, answers: [String], said: String, why: String) throws {
    let program = try StandIn(
        agent, StandIn.answering + "\nprint STDERR '\(said)'; exit 1;")
    try program.put("answers", answers.map { $0 + "\n" }.joined(separator: "\u{1E}"))
    let error = #expect(throws: RPCError.self) { try program.copier.make(of: "chat", before: "3") }
    #expect(error?.message == why)
    #expect(agent == "crush" || (try? program.noted("told"))?.split(separator: "\u{1E}").count == answers.count)
}

/// A program that dies before it answers, or never does, ends the wait for its answer and what writes to it.
@Test func aProgramThatNeverAnswersIsGivenUp() async throws {
    // Its child reads on, and notes that nobody writes any more.
    let dies = try StandIn(
        "pi", "exit 0 if fork; close STDOUT; close STDERR; 1 while <STDIN>; open my $f, '>', 'ended';")
    let ended = dies.dir.appendingPathComponent("ended").path
    #expect(throws: RPCError.self) { try dies.copier.make(of: "chat") }
    #expect(try await waitFor(10) { FileManager.default.fileExists(atPath: ended) })
    var silent = try StandIn("grok", "sleep 60").copier
    silent.timeLimit = 1
    let error = #expect(throws: RPCError.self) { try silent.make(of: "chat") }
    #expect(error?.message == "Grok couldn't copy the chat. It took too long.")
}

/// Every agent whose chats offer a fork has a way here, or goes one of the two of their own (`ForkCopy.isOwn`).
@Test func eachAgentThatForksIsCopied() {
    let own = AgentManifest.presets.filter { $0.forks && $0.transcript != .claude && $0.transcript != .codex }
    #expect(Set(own.map(\.id)) == Set(Copied.all.map(\.agent) + ["kilo"]))
    #expect(own.allSatisfy { $0.resumeIdFlag != nil })
}

/// Pi's stand-in in a chat of three turns. Asked for a copy it writes one, of the lines before the message it is given,
/// `-p` answers in the copy it is given, and in a terminal it waits.
private struct PiChat {
    let dir: URL, d: Daemon, c: RPCClient, chat: Session
    var own: String { dir.appendingPathComponent("chat.jsonl").path }
    func copy(_ number: Int) -> String { dir.appendingPathComponent("copy\(number).jsonl").path }

    init() async throws {
        dir = URL(fileURLWithPath: try #require(Paths.real(tmp().path)))
        let program = dir.appendingPathComponent("pi")
        try #"""
        #!/bin/sh
        cd '\#(dir.path)'
        if [ "$2" = "rpc" ]; then
          echo "$PI_SAID, $PI_OWN" > ran
          for from; do :; done
          number=$(($(cat made 2>/dev/null || echo 0) + 1)); echo $number > made; copy=$PWD/copy$number.jsonl
          while read -r line; do case "$line" in
            *clone*) cp "$from" "$copy"; echo '{"id":"1","success":true}';;
            *fork*) id=${line#*entryId\":\"}; id=${id%%\"*}; sed "/\"id\":\"$id\"/,\$d" "$from" > "$copy"
              echo '{"id":"1","success":true}';;
            *get_state*) echo "{\"id\":\"2\",\"data\":{\"sessionFile\":\"$copy\"}}";;
          esac; done
          exit 0
        fi
        case " $* " in *" -p "*)
          printf '%s\n' "$@" > asked
          echo '{"type":"message_update","assistantMessageEvent":{"type":"text_start"}}'
          echo '{"type":"message_update","assistantMessageEvent":{"type":"text_delta","delta":"To spread them out."}}'
          echo '{"type":"message_end","message":{"role":"assistant","stopReason":"stop"}}'
          exit 0;;
        esac
        printf 'ready\n> '
        exec cat
        """#.write(to: program, atomically: true, encoding: .utf8)
        chmod(program.path, 0o755)
        let lines = ["Add a retry", "Move the timer", "Write it down"].enumerated().flatMap { index, prompt in
            [
                #"{"type":"message","id":"m\#(index)","timestamp":"2026-12-22T09:4\#(index):00.000Z","message":"#
                    + #"{"role":"user","content":[{"type":"text","text":"\#(prompt)"}]}}"#,
                #"{"type":"message","id":"a\#(index)","timestamp":"2026-12-22T09:4\#(index):30.000Z","message":"#
                    + #"{"role":"assistant","content":[{"type":"text","text":"Done."}],"stopReason":"stop"}}"#
            ]
        }
        let file = dir.appendingPathComponent("chat.jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        var pi = AgentManifest(id: "pi", name: "Pi", command: program.path, args: ["--session", file.path])
        (pi.transcript, pi.resumeIdFlag) = (.pi, "--session")
        pi.env = ["PI_SAID": "in settings", "PI_OWN": "in settings"]
        (d, c, _) = try daemon(agents: [pi])
        var start = SessionCreate(cwd: dir.path, agent: "pi", title: "Uploads")
        start.env = ["PI_OWN": "in the chat"]
        chat = try await c.call(start)
        let id = chat.id, live = d.sessions
        #expect(try await waitFor(30) { live.existing(id)?.startedUp == true })
    }
    func said(in file: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: file), encoding: .utf8) }
    func prompts(of id: String) async throws -> [String]? {
        try await c.call(SessionConversation(id: id))?.turns.filter { $0.role == .user }.map(\.text)
    }
    func close(_ ids: String...) async throws { for id in ids { _ = try await c.call(SessionKill(id: id)) } }
}

/// The turns are offered, a fork opens a copy beside the chat, going back opens one in its place, and the version it
/// left opens in a copy too. The chat's first conversation stays as it was.
@Test func anotherAgentsChatForksAndGoesBack() async throws {
    let f = try await PiChat()
    defer { f.d.stop() }
    let was = try f.said(in: f.own), points = try await f.c.call(SessionForkPoints(id: f.chat.id))
    #expect(points.map(\.prompt) == ["Move the timer", "Add a retry"])
    let fork = try await f.c.call(SessionFork(id: f.chat.id, after: try #require(points.first).id))
    #expect(fork.argv.suffix(2) == ["--session", f.copy(1)] && fork.title == "Uploads (fork)")
    #expect(try await f.prompts(of: fork.id) == ["Add a retry", "Move the timer"])
    #expect(try f.said(in: f.dir.appendingPathComponent("ran").path) == "in settings, in the chat\n")   // as it runs
    let whole = try await f.c.call(SessionFork(id: f.chat.id))
    #expect(try whole.argv.last == f.copy(2) && f.said(in: f.copy(2)) == was)
    await #expect(throws: RPCError.self) { try await f.c.call(SessionFork(id: f.chat.id, after: "m9")) }

    /// The file whoever shows the chat is told of as it grows.
    let watched = ChatFile(.of(f.d))
    func shown() throws -> String? {
        let live = try #require(f.d.sessions.existing(f.chat.id))
        return watched.file(of: live.snapshot, live)?.path
    }
    #expect(try shown() == f.own)
    let back = SessionGoBack(id: f.chat.id, after: try #require(points.last).id, answers: 2, files: 0)
    #expect(try await f.c.call(back))
    #expect(try shown() == f.copy(3))
    let row = try #require(try await f.c.call(SessionList()).first { $0.id == f.chat.id })
    #expect(row.argv.suffix(2) == ["--session", f.copy(3)] && row.earlier?.map(\.conversation) == [f.own])
    #expect(try await f.prompts(of: f.chat.id) == ["Add a retry"])
    let version = try await f.c.call(SessionFork(id: f.chat.id, earlier: f.own))
    #expect(try version.argv.last == f.copy(4) && f.said(in: f.copy(4)) == was && f.said(in: f.own) == was)
    try await f.close(f.chat.id, fork.id, whole.id, version.id)
}

/// The copy is made first and answers there, the next question goes to the same one, and it opens as a chat.
@Test func anotherAgentAnswersAsideInACopy() async throws {
    let f = try await PiChat()
    defer { f.d.stop() }
    func asked() throws -> [String] {
        try f.said(in: f.dir.appendingPathComponent("asked").path).components(separatedBy: "\n")
    }
    let answer = try await f.c.call(SessionAside(id: f.chat.id, ask: "1", question: "Why?"))
    #expect(answer == .init(text: "To spread them out.", conversation: f.copy(1)))
    #expect(try asked().prefix(3) == ["--session", f.copy(1), "-p"] && asked().contains("Why?"))
    let more = try await f.c.call(SessionAside(id: f.chat.id, ask: "2", question: "Always?", conversation: f.copy(1)))
    #expect(try more.conversation == f.copy(1) && asked().contains("Always?"))
    let chat = try await f.c.call(SessionFork(id: f.chat.id, earlier: f.copy(1)))
    #expect(chat.argv.last == f.copy(2))
    try await f.close(f.chat.id, chat.id)
}

/// A question aside is answered with the chat's model and effort, and never in a mode that lets the agent work.
/// OpenCode and Kilo are given an agent for it that may only read.
@Test(arguments: [
    (
        "grok", ["--model", "m", "--reasoning-effort", "high", "--permission-mode", "auto", "--resume", "chat"],
        ["--model", "m", "--reasoning-effort", "high", "--resume", "copy"]
    ),
    ("copilot", ["--model", "m", "--mode", "autopilot"], ["--model", "m", "--resume", "copy"]),
    ("qwen", ["--approval-mode", "yolo", "--resume", "chat"], ["--resume", "copy"]),
    ("opencode", ["-m", "a/m", "--auto"], ["run", "--session", "copy"]),
    ("kilo", ["--auto"], ["run", "--session", "copy"])
])
func anAsideKeepsTheModelAndNotTheMode(agent: String, argv: [String], opens: [String]) throws {
    let agent = try #require(AgentManifest.presets.first { $0.id == agent })
    let copier = AgentCopy(agent: agent, cwd: "/", env: [:])
    let command = try copier.asking("program", "copy", "Why?", ["program"] + argv)
    let begin = try #require(command.firstIndex(of: "program"))
    #expect(Array(command[begin...].prefix(opens.count + 1)) == ["program"] + opens)
    #expect(command.contains("Why?") && Set(command).isDisjoint(with: ["auto", "autopilot", "yolo", "--auto"]))
    guard let named = command.firstIndex(of: "--agent") else { return }
    let given = try #require(command.prefix(begin).last?.split(separator: "=", maxSplits: 1).last)
    let settings = try JSONDecoder().decode(JSONValue.self, from: Data(given.utf8))
    #expect(settings["agent"]?[command[named + 1]]?["permission"]?["*"]?.string == "deny")
}
