import AgentData
import Agents
import Core
import Foundation
import os

/// The questions asked beside the chats' work (`session.aside`). A copy of the chat's conversation answers each one and
/// ends: it has no tools, and the chat goes on without hearing of it.
/// Limit: the copies stay in the agent's own folder (Kelp writes in none). Claude Code and Codex don't list them, the
/// others do.
final class Asides: Sendable {
    private struct State {
        /// The programs that answer now, by the question, and the questions stopped before theirs began.
        var running: [String: pid_t] = [:], stopped: Set<String> = []
        /// The conversations that answered, each with its chat.
        var made: [String: String] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let live: SessionTable, setup: SessionSetup, clients: Clients, offloads: Slots
    static let timeLimit: TimeInterval = 300
    /// Those who speak for the agents in spoken calls: beside the chats' work too.
    let speakers: Speakers

    init(live: SessionTable, setup: SessionSetup, clients: Clients, offloads: Slots) {
        self.live = live
        self.setup = setup
        self.clients = clients
        self.offloads = offloads
        speakers = Speakers(setup: setup, clients: clients)
    }

    /// Whether `conversation` answered a question about the chat `id`, since kelpd started.
    func answered(_ conversation: String, of id: String) -> Bool { state.withLock { $0.made[conversation] == id } }

    func stop(_ ask: String) {
        let pid = state.withLock { state in
            if state.running[ask] == nil { state.stopped.insert(ask) }
            return state.running[ask]
        }
        if let pid { Subprocess.stopTree(pid) }
    }

    func answer(_ aside: SessionAside, conn: Int) throws -> SessionAside.Answer {
        guard let old = try setup.store.session(aside.id) else { throw RPCError.noSession(aside.id) }
        let manifest = try setup.manifest(old.agent, command: nil, fallbackArgv: old.argv)
        let copy = ForkCopy(old: old, live: live[aside.id], manifest: manifest, setup: setup)
        if let more = aside.conversation, !answered(more, of: aside.id) {
            throw RPCError.invalidParams("That answer can't be asked about any more. Ask again.")
        }
        guard let latest = aside.conversation ?? copy.conversation else {
            throw RPCError.invalidParams("\(manifest.name)'s chat has no conversation here to ask about yet.")
        }
        defer {
            state.withLock {
                $0.running[aside.ask] = nil
                $0.stopped.remove(aside.ask)
            }
        }
        let more = aside.conversation != nil, prompt = Self.prompt(aside)
        let program = try LoginPath.resolve(manifest.command)
        let servers = manifest.transcript == .codex ? try Self.servers(manifest.name, program, old.cwd, copy.env) : nil
        // Claude Code and Codex make the copy as they answer in it, the others before.
        let conversation = copy.isOwn || more ? latest : try copy.copier.make(of: latest)
        let other = copy.isOwn ? nil : try copy.copier.asking(program, conversation, prompt, old.argv)
        let words = OSAllocatedUnfairLock(initialState: AsideWords())
        let clients = clients
        let run = { (older: Bool) in
            try Subprocess.run(
                other
                    ?? Self.arguments(program, codex: servers, conversation, prompt, more: more, older: older),
                cwd: old.cwd, env: copy.env, stdin: Data(), timeLimit: Self.timeLimit,
                started: { [self] pid in started(aside.ask, pid) },
                heard: { data in
                    let said = words.withLock { $0.hear(data) ? $0.text : nil }
                    if let said { clients.notify(AsideEvent(ask: aside.ask, text: said), to: [conn]) }
                })
        }
        let out = servers != nil || other != nil ? try run(false) : try SessionRecap.ask(run)
        let said = words.withLock(\.self)
        guard out.status == 0, said.failure == nil, !said.text.isEmpty,
            let made = copy.isOwn ? said.conversation : conversation
        else { throw Self.failed(manifest.name, out, said.failure) }
        state.withLock { $0.made[made] = aside.id }
        return .init(text: said.text, conversation: made)
    }

    private static func failed(_ name: String, _ out: Subprocess.Output, _ said: String? = nil) -> RPCError {
        let why = ProviderError.words(said ?? String(decoding: out.stderr, as: UTF8.self))
        let short = String(why.trimmingCharacters(in: .whitespacesAndNewlines).suffix(300))
        return .internalError(
            out.timedOut
                ? "\(name) took too long to answer." : "\(name) didn't answer." + (short.isEmpty ? "" : " " + short))
    }

    /// Notes the program that answers `ask`, and stops it when the question was taken back meanwhile.
    private func started(_ ask: String, _ pid: pid_t) {
        let stopped = state.withLock { state in
            state.running[ask] = pid
            return state.stopped.contains(ask)
        }
        if stopped { Subprocess.stopTree(pid) }
    }

    /// The question as the copy gets it. How to answer comes with each one, because Claude Code keeps a conversation's
    /// first system prompt. It stands first, so a question isn't read as a slash command or an option, in a tag that
    /// chats leave out, for the copy opened as one. Some programs read a file named after an @ by themselves, tools or
    /// not: a character nobody sees comes between (`AsideWords` drops it from the answer).
    static func prompt(_ aside: SessionAside) -> String {
        let how =
            "Asked aside: answer in a few sentences from what you know already. "
            + "No tool works here, so when the answer takes one, say that you can't look here."
        let quote = aside.quote.map { "> " + $0.replacingOccurrences(of: "\n", with: "\n> ") }
        return ["<kelp-aside>\(how)</kelp-aside>", quote, aside.question].compactMap(\.self).joined(separator: "\n\n")
            .replacingOccurrences(of: "@", with: "@\u{2060}")
    }

    /// Claude Code's tools are refused, not taken away, so the conversation is read from the cache
    /// (`SessionRecap.arguments`). Codex's are switched off kind by kind, and its MCP `servers` by name: the read-only
    /// sandbox stops neither what a server does nor a command the person allowed for good. A patch it does stop.
    /// Limit: a kind of tool that a later Codex adds is offered until it is named here.
    static func arguments(
        _ program: String, codex servers: [String]?, _ conversation: String, _ prompt: String, more: Bool,
        older: Bool = false
    ) -> [String] {
        guard let servers else {
            return [program, "-p", prompt, "--resume", conversation] + (more ? [] : ["--fork-session"])
                + ["--output-format", "stream-json", "--verbose", "--include-partial-messages"]
                + SessionRecap.withoutTools(older: older)
        }
        let off = servers.map { "\($0.debugDescription)={enabled=false}" }.joined(separator: ",")   // quoted as in TOML
        return [program, "exec", "--sandbox", "read-only", "--json", "--skip-git-repo-check"]
            + ["shell_tool", "view_image", "apps", "plugins", "goals", "hooks"].flatMap { ["--disable", $0] }
            + ["-c", "agents.enabled=false", "-c", #"web_search="disabled""#, "-c", "mcp_servers={\(off)}"]
            + [more ? "resume" : "fork", conversation, prompt]
    }

    /// The MCP servers in the person's settings and the project's, by the names Codex lists them under.
    private static func servers(
        _ name: String, _ codex: String, _ cwd: String, _ env: [String: String]
    ) throws -> [String] {
        struct Server: Decodable { var name: String }
        let out = try Subprocess.run(
            [codex, "--disable", "plugins", "--disable", "apps", "mcp", "list", "--json"], cwd: cwd, env: env,
            timeLimit: 30)
        guard out.status == 0 else { throw failed(name, out) }
        return try JSONDecoder().decode([Server].self, from: out.stdout).map(\.name)
    }
}

/// What an agent prints as it answers, line by line: Claude Code (`--output-format stream-json`), Codex
/// (`exec --json`), and the others as `AgentCopy.asking` starts them.
struct AsideWords {
    /// All it said so far, each message a paragraph of its own.
    private(set) var text = ""
    private(set) var conversation: String?, failure: String?
    private var rest = Data()

    /// Takes the next piece of the output, and returns whether it said more.
    mutating func hear(_ data: Data) -> Bool {
        let before = text
        rest += data
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(rest[rest.startIndex..<end])
            rest = Data(rest[rest.index(after: end)...])
            do { take(try JSONDecoder().decode(JSONValue.self, from: line)) } catch {
                Log.session.debug("a line of an answer isn’t JSON: \(error.localizedDescription)")
            }
        }
        text.removeAll { $0 == "\u{2060}" }   // repeated from the question (`Asides.prompt`)
        return text != before
    }

    private mutating func take(_ entry: JSONValue) {
        switch entry["type"]?.string {
        case "system": conversation = entry["session_id"]?.string ?? conversation
        case "stream_event":
            let event = entry["event"]
            switch event?["type"]?.string {
            case "content_block_start" where event?["content_block"]?["type"]?.string == "text": paragraph()
            case "content_block_delta": text += event?["delta"]?["text"]?.string ?? ""
            default: break
            }
        case "result" where entry["is_error"]?.bool == true:
            let error = entry["error"]?["message"] ?? entry["errors"]?.array?.first   // Qwen Code's, Claude Code's
            failure = entry["result"]?.string ?? error?.string ?? ""
        case "thread.started": conversation = entry["thread_id"]?.string
        case "item.completed" where entry["item"]?["type"]?.string == "agent_message":
            paragraph()
            text += entry["item"]?["text"]?.string ?? ""
        case "turn.failed": failure = entry["error"]?["message"]?.string ?? ""
        default: other(entry)
        }
    }

    private mutating func other(_ entry: JSONValue) {
        let data = entry["data"]
        switch entry["type"]?.string {
        case "message_update":   // Pi's and oh-my-pi's
            let event = entry["assistantMessageEvent"]
            switch event?["type"]?.string {
            case "text_start": paragraph()
            case "text_delta": text += event?["delta"]?.string ?? ""
            default: break
            }
        case "message_end" where entry["message"]?["role"]?.string == "assistant":   // it may try again
            let message = entry["message"]
            failure = message?["stopReason"]?.string == "error" ? message?["errorMessage"]?.string ?? "" : nil
        case "text":   // OpenCode's and Kilo's, each whole, or a piece of Grok's
            if entry["part"] != nil { paragraph() }
            text += entry["part"]?["text"]?.string ?? data?.string ?? ""
        case "assistant.message_start", "tool_call": paragraph()   // Copilot's, and Grok's between two messages
        case "assistant.message_delta": text += data?["deltaContent"]?.string ?? ""
        case "session.error": failure = data?["message"]?.string ?? ""
        case "error":
            let error = entry["error"]
            failure =
                entry["message"]?.string ?? error?["data"]?["message"]?.string ?? error?["message"]?.string ?? ""
        default: break
        }
    }

    private mutating func paragraph() {
        if !text.isEmpty, !text.hasSuffix("\n\n") { text += "\n\n" }
    }
}

extension SessionAside: AsyncHandled {
    static let agents = AgentAccess.none   // the user's own question; an agent asks another with `kelp session`
    func handle(_ asides: Asides, conn: Int) async throws -> Answer {
        try await asides.run(self, conn: conn)
    }
}

extension SessionAsideStop: Handled {
    static let agents = AgentAccess.none
    func handle(_ asides: Asides) throws -> Done {
        asides.stop(ask)
        return Done()
    }
}

extension Asides {
    func run(_ aside: SessionAside, conn: Int) async throws -> SessionAside.Answer {
        try await offloads.run { try self.answer(aside, conn: conn) }
    }
}
