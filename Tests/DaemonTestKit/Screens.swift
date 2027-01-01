import Agents
import Core
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon

/// A chat with a stand-in agent, what a client was told of its questions, and the keys it got (`KEYS`).
struct Asked {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String, keys: String
    private let heard = OSAllocatedUnfairLock<[Session]>(initialState: [])
    /// The rows a client was told that say it asks, in order.
    var told: [Session] { heard.withLock { $0 } }
    init(_ manifest: AgentManifest) async throws {
        w = try daemon(agents: [manifest])
        w.c.onNotification = { [heard] name, params in
            guard name == Session.name, let row = try? params.decode(Session.self), row.status == .waiting else {
                return
            }
            heard.withLock { $0.append(row) }
        }
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: manifest.id)).id
        keys = manifest.env["KEYS"] ?? ""
    }
    /// As if its first prompt was sent, and it asks amid the turn.
    func prompted() { w.d.sessions.existing(id)?.state.withLock { $0.typedYet = true } }
    func row() async throws -> Session? { try await w.c.call(SessionList()).first { $0.id == id } }
    var pressed: String? { FileManager.default.contents(atPath: keys).map { String(decoding: $0, as: UTF8.self) } }
}

/// An agent that draws `screen`, notes each key it gets, draws `then` after the first that isn't `ends`, and says it is
/// `after` once `ends` is one of them.
func asker(
    _ id: String, _ screen: String, reports: String = "", then: String = "", ends: String, after: String = "working"
) -> AgentManifest {
    let script = """
        stty -icanon -echo; printf '%s' "$1"; printf '\\033[2J\\033[H%s\\n' "$0"
        while IFS= read -rsn1 k; do
          if [ -z "$k" ]; then k=RET; fi
          printf '%s;' "$(printf '%s' "$k" | tr '\\033' 'E')" >> "$2"
          if [ -n "$4" ] && [ "$k" != "$3" ]; then printf '\\033[2J\\033[H%s\\n' "$4"; fi
          if [ "$k" = "$3" ]; then printf '\\033[2J\\033[Hgone\\n'; [ -n "$1" ] && printf '\\033]7501;state=%s\\007' "$5"; fi
        done
        """
    let keys = tmp().path + "-keys"
    return AgentManifest(
        id: id, name: "Asker", command: "/bin/bash", args: ["-c", script, screen, reports, keys, ends, then, after],
        env: ["KEYS": keys])
}

/// An agent that shows what is written into its file, as Grok draws: whole frames, each between two marks.
struct DrawingAgent {
    let w: World, id: String, live: LiveSession
    private let file: URL

    /// `args`: what its command says beside that.
    init(_ agent: String = "grok", args: [String] = []) async throws {
        file = tmp().appending(path: UUID().uuidString)
        try Data().write(to: file)
        w = try await world(agents: [
            .init(
                id: agent, name: agent, command: "/bin/sh",
                args: ["-c", "stty raw -echo; printf .; exec tail -n +1 -f '\(file.path)'"] + args)
        ])
        id = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: agent)).id
        live = try #require(w.d.sessions.existing(id))
        try await waitFor(10) { printed == 1 }
    }
    private var printed: Int { live.state.withLock { $0.logSize } }

    /// Returns once the session has all of it.
    func print(_ text: String) async throws {
        let all = printed + text.utf8.count, handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try await waitFor(10) { printed == all }
    }

    /// Draws `rows` over its field.
    func draw(_ rows: [String], first: Bool = true) async throws { try await print(Self.frame(rows, first: first)) }

    /// `first`: a message begins in the first of `rows`, so that one has the time beside it.
    static func frame(_ rows: [String], first: Bool = true) -> String {
        let time = first ? "\u{1B}[60G10:00" : ""
        return begin + ([rows[0] + time] + rows.dropFirst()).map { "     \($0)" }.joined(separator: "\r\n") + end
    }
    static let begin = "\u{1B}[?2026h\u{1B}[H\u{1B}[2J"
    static let end = "\r\n\r\n    ⠹ Working…\r\n\r\n  ╭────\r\n  │ ❯\r\n  ╰────\u{1B}[?2026l"

    /// Returns once its turn has begun or is over: a hook's answer comes before that.
    func turn(_ event: String) async throws {
        let begins = event == "working"
        _ = try await w.c.call(SessionHook(id: id, event: event, hookName: begins ? "UserPromptSubmit" : "Stop"))
        try await waitFor(10) { (live.turnStarted != nil) == begins }
    }
}

/// An agent that reports itself through hooks (Claude Code's), as the daemon reads them.
func hooked() -> LiveSession.State {
    LiveSession.State(
        record: Session(cwd: "/", command: "claude", agent: "claude"),
        manifest: AgentManifest(
            id: "claude", name: "Claude Code", command: "claude", hooks: .settingsFlag("--settings")),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "s"))
}

extension DrawingAgent {
    /// Kilo's line, under its field.
    func fails(_ times: Int, in wait: Int? = nil, _ why: String = "Rate limited") async throws {
        let again = wait.map { " in \($0)s" } ?? ""
        try await print(Self.begin + "  ╹▀▀▀\r\n   ⬝⬝⬝■■■■■ \(why) [retrying\(again) attempt #\(times)]" + Self.end)
    }
}

extension LiveSession {
    var isHeld: Bool { state.withLock(\.kept.holding) }
}
