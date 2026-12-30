import Agents
import Core
import Foundation
import LSPKit
import os

/// A copy of a conversation that the agent's own program makes, for the agents besides Claude Code and Codex. The
/// program runs without its terminal for that and asks no model, and the conversation stays as it is.
/// Limit: the copy stays in the agent's own list of conversations, where Kelp deletes nothing.
struct AgentCopy {
    let agent: AgentManifest, cwd: String, env: [String: String]
    var timeLimit: TimeInterval = 60

    private typealias Line = [String: JSONValue]
    /// What the program is started with and told, and where its answers say what the copy is called.
    private struct Way {
        var arguments: [String], told: [Line] = [], id: [String]
        /// What takes the copy back to the message, from a program that first gives the copy its name.
        var back: (@Sendable (String) -> Line)?
    }

    /// Copies `conversation` up to the message `before` (`ForkPoints.others`), or all of it, and returns what the agent
    /// opens the copy by.
    func make(of conversation: String, before: String? = nil) throws -> String {
        let program = try LoginPath.resolve(agent.command)
        guard let way = try way(conversation, before) else {
            throw RPCError.invalidParams("\(agent.name)'s chats can't be forked.")
        }
        let (answers, printed) = agent.id == "kilo" ? try served(program, way) : try told(program, way)
        let failed = answers.lazy.compactMap { $0["error"] }.first
        // Pi says the copy's file, and the conversation may be known by its id.
        guard failed == nil, let id = answers.lazy.reversed().compactMap({ Self.name(in: $0, way.id) }).first,
            !id.contains(conversation)
        else {
            let said =
                failed.map { $0["message"]?.string ?? $0.string ?? "" } ?? answers.last?["data"]?["message"]?.string
            let why = ProgramError.firstSentence(said ?? printed)
            throw RPCError.internalError(
                "\(agent.name) couldn't copy the chat." + (why.map { " " + $0.prefix(300) } ?? ""))
        }
        return id
    }

    /// What a program that gave no reason in an answer says of it.
    private static func printed(_ out: Subprocess.Output) -> String {
        out.timedOut ? "It took too long." : String(decoding: out.stderr, as: UTF8.self)
    }

    private static func name(in answer: JSONValue, _ path: [String]) -> String? {
        path.reduce(answer) { $0?[$1] }?.string.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func way(_ conversation: String, _ before: String?) throws -> Way? {
        let source = JSONValue.string(conversation), here = JSONValue.string(cwd)
        /// `fields`, and `key` with the message when there is one.
        func with(_ key: String, _ fields: Line = [:]) -> Line {
            before.map { fields.merging([key: .string($0)]) { $1 } } ?? fields
        }
        let bare = ["--mode", "rpc", "--no-extensions", "--no-skills", "--offline"]
        let hello = Self.call(1, "initialize", ["protocolVersion": 1, "clientCapabilities": .object([:])])
        switch agent.id {
        case "pi":
            return Way(
                arguments: bare + ["--no-mcp", "--session", conversation],
                told: [
                    with("entryId", ["id": "1", "type": before == nil ? "clone" : "fork"]),
                    ["id": "2", "type": "get_state"]
                ],
                id: ["data", "sessionFile"])
        case "omp":
            // It opens the copy at its start, and goes back in it: the turns after stay there as a branch it left.
            let back = before == nil ? [] : [with("entryId", ["id": "1", "type": "navigate_tree"])]
            return Way(
                arguments: bare + ["--no-lsp", "--no-title", "--fork", conversation],
                told: back + [["id": "2", "type": "get_session_stats"]], id: ["data", "sessionFile"])
        case "opencode":
            // Limit: OpenCode 1 has no such command, and says so.
            return Way(
                arguments: [
                    "api", "--standalone", "POST", "/api/session/\(conversation)/fork", "-d", try text(with("before"))
                ],
                id: ["data", "id"])
        case "kilo": return Way(arguments: [conversation, try text(with("messageID"))], id: ["id"])
        case "copilot":
            return Way(
                arguments: ["--headless", "--no-auto-update", "--stdio"],
                told: [
                    Self.call(1, "connect", [:]),
                    Self.call(2, "sessions.fork", with("toEventId", ["sessionId": source]))
                ], id: ["result", "sessionId"])
        case "grok":
            var copy = ["sourceSessionId": source, "sourceCwd": here, "newCwd": here]
            copy["targetPromptIndex"] = before.flatMap(Int.init).map { .int($0 - 1) }   // the last one it keeps
            return Way(
                arguments: ["agent", "stdio"], told: [hello, Self.call(2, "_x.ai/session/fork", copy)],
                id: ["result", "newSessionId"])
        case "qwen":
            let copy: Line = ["sessionId": source, "cwd": here, "mcpServers": .array([])]
            var way = Way(
                arguments: ["--acp"], told: [hello, Self.call(2, "session/fork", copy)], id: ["result", "sessionId"])
            guard let before else { return way }
            way.back = { copy in
                // A message's id begins with its conversation's, in the copy with the copy's.
                let message = JSONValue.string(before.replacingOccurrences(of: conversation, with: copy))
                return Self.call(
                    3, "rewindSession", ["sessionId": .string(copy), "promptId": message, "rewindFiles": false])
            }
            return way
        default: return nil
        }
    }

    /// The command that answers `prompt` in the copy `conversation`, without the terminal, with the model and the
    /// effort `argv` chose for the chat, and without a tool. Nobody could answer there when one has to ask, and the
    /// chat's own rules aren't all in force: those of its command line, or of an extension.
    /// Limit: Pi's and oh-my-pi's extensions stay off, and so do the models they bring.
    func asking(_ program: String, _ conversation: String, _ prompt: String, _ argv: [String]) throws -> [String] {
        let tuning = AgentTuning(agent: agent.id)
        var choice = tuning?.chosen(in: argv) ?? .init()
        choice.mode = nil
        let open =
            tuning?.argv([program], conversation: conversation, choice) ?? [program, "run", "--session", conversation]
        switch agent.id {
        case "pi":
            return open + ["-p", "--mode", "json", "--no-extensions", "--no-mcp", "--offline", "--no-tools", prompt]
        case "omp":
            return open + ["-p", "--mode", "json", "--no-extensions", "--no-title", "--no-tools", prompt]
        case "opencode":
            return ["/usr/bin/env", OpenCode2.serverConfig + "=" + Self.withoutTools] + open
                + [OpenCode2.standalone, "--format", "json", "--agent", "kelp-aside", prompt]
        case "kilo":
            return ["/usr/bin/env", SessionSetup.kiloConfig + "=" + Self.withoutTools] + open
                + ["--format", "json", "--agent", "kelp-aside", prompt]
        case "copilot":
            return open + ["-p", prompt, "--no-auto-update", "--output-format", "json", "--stream", "on"]
                + ["--available-tools", "none"]   // the name of no tool
        case "grok":
            // Its list has to name a tool, and leaves in the two that call MCP servers: all three are taken away again.
            return open + ["-p", prompt, "--output-format", "streaming-json", "--tools", "todo_write"]
                + ["--disallowed-tools", "todo_write,search_tool,use_tool"]
        case "qwen":
            // Its list leaves in what touches no file, such as a message to another chat. Those are taken away by name,
            // and a call of one that a later version adds ends the answer.
            return open + ["-p", prompt, "--approval-mode", "default", "--allowed-mcp-server-names", "none"]
                + ["--core-tools", "none", "--max-tool-calls", "0", "--exclude-tools"] + Self.qwenTools
                + ["--output-format", "stream-json", "--include-partial-messages"]
        default: throw RPCError.invalidParams("\(agent.name) can't be asked aside.")
        }
    }

    /// The settings that add an agent without tools to OpenCode's and Kilo's. The person's rules for one of the same
    /// name would hold for it too.
    private static let withoutTools = #"{"agent":{"kelp-aside":{"mode":"primary","permission":{"*":"deny"}}}}"#
    private static let qwenTools = [
        "agent", "enter_worktree", "exit_worktree", "get_context_remaining", "get_goal", "list_agents",
        "prune_tool_result", "record_artifact", "report_findings", "send_message", "skill", "task_stop", "tool_call",
        "tool_search", "update_goal"
    ]

    private func text(_ fields: Line) throws -> String {
        String(decoding: try JSONEncoder().encode(fields), as: UTF8.self)
    }

    private static func call(_ id: Int, _ method: String, _ params: Line) -> Line {
        ["jsonrpc": "2.0", "id": .int(id), "method": .string(method), "params": .object(params)]
    }

    /// Runs the program and tells it one thing after another, each once the one before is answered: Pi answers what it
    /// has open before the copy it was asked for is. The input ends after that, and the program with it.
    private func told(_ program: String, _ way: Way) throws -> (answers: [JSONValue], printed: String) {
        struct State { var lines = LineBuffer(), frames = LSPFramer(), answers: [JSONValue] = [], over = false }
        let state = OSAllocatedUnfairLock(initialState: State()), news = DispatchSemaphore(value: 0)
        let framed = agent.id == "copilot"
        @Sendable func answer(to line: Line) -> JSONValue? {
            while true {
                let (found, over) = state.withLock { state in
                    (state.answers.first { $0["id"] == line["id"] }, state.over)
                }
                if found != nil || over { return found }
                news.wait()
            }
        }
        let out = try Subprocess.run(
            [program] + way.arguments, cwd: cwd, env: env, stdin: Data(), timeLimit: timeLimit,
            heard: { data in
                state.withLock { state in
                    let said = framed ? state.frames.append(data) : state.lines.append(data)
                    state.answers += said.compactMap(Self.answer)
                }
                news.signal()
            },
            more: { say in
                var copy: String?
                func tell(_ line: Line) -> Bool {
                    guard let body = Log.session.attempt("asking for a copy", { try JSONEncoder().encode(line) }) else {
                        return false
                    }
                    say(framed ? LSPFramer.frame(body) : body + [10])
                    let answer = answer(to: line)
                    copy = answer.flatMap { Self.name(in: $0, way.id) } ?? copy
                    return answer != nil && answer?["error"] == nil
                }
                if way.told.allSatisfy(tell), let copy, let back = way.back { _ = tell(back(copy)) }
            })
        defer { news.signal() }   // whoever still waits to write learns that it ended without an answer
        return state.withLock { state in
            state.over = true
            return (state.answers + [state.lines.takeRemainder()].compactMap(Self.answer), Self.printed(out))
        }
    }

    /// A line that is an answer. Programs print other lines too, and ask things themselves.
    private static func answer(_ line: Data) -> JSONValue? {
        guard line.first == UInt8(ascii: "{") else { return nil }
        let said = Log.session.attempt("reading what a copy is called") {
            try JSONDecoder().decode(JSONValue.self, from: line)
        }
        return said?["method"] == nil ? said : nil
    }

    /// Kilo copies a conversation when its server is asked, so that runs for as long as this takes, with a password
    /// that nobody else knows.
    private func served(_ program: String, _ way: Way) throws -> (answers: [JSONValue], printed: String) {
        struct State { var pid: pid_t = 0, said = "", asked = false, answer = Data() }
        let state = OSAllocatedUnfairLock(initialState: State()), password = UUID().uuidString
        let http = OpenBotAPI.connection()   // for this Mac only
        defer { http.finishTasksAndInvalidate() }
        let out = try Subprocess.run(
            [program, "serve", "--port", "0", "--hostname", "127.0.0.1"], cwd: cwd,
            env: env.merging(["KILO_SERVER_PASSWORD": password]) { $1 }, timeLimit: timeLimit,
            started: { pid in state.withLock { $0.pid = pid } },
            heard: { [timeLimit] data in
                let server = state.withLock { state -> URL? in
                    state.said += String(decoding: data, as: UTF8.self)
                    guard !state.asked, let found = state.said.firstMatch(of: /http:\/\/127\.0\.0\.1:\d+(?=\s)/) else {
                        return nil
                    }
                    state.asked = true
                    return URL(string: String(found.output))
                }
                guard let server else { return }
                var ask = URLRequest(
                    url: server.appending(path: "session/\(way.arguments[0])/fork"), timeoutInterval: timeLimit)
                ask.httpMethod = "POST"
                ask.httpBody = Data(way.arguments[1].utf8)
                ask.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let who = Data("kilo:\(password)".utf8).base64EncodedString()
                ask.setValue("Basic " + who, forHTTPHeaderField: "Authorization")
                http.dataTask(with: ask) { data, _, _ in
                    let pid = state.withLock { state in
                        state.answer = data ?? Data()
                        return state.pid
                    }
                    Subprocess.stopTree(pid)
                }.resume()
            })
        return ([state.withLock(\.answer)].compactMap(Self.answer), Self.printed(out))
    }
}
