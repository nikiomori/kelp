import AgentData
import Core
import Foundation

extension Conversations {
    /// The file the chat view and the phone read `session`'s conversation from: `conversationFile`, and the ones only
    /// `ChatLines` can read (Grok's updates, Antigravity's database).
    func chatFile(of session: Session, live: LiveSession?) -> URL? {
        switch session.agent {
        case "grok": Self.grokFile(of: session, root: UsageFormat.grok.defaultRoot)
        case "antigravity":
            Self.antigravityFile(of: session, open: live.map { _ in Self.openDatabases(pid: session.pid) })
        default: conversationFile(of: session, live: live)
        }
    }

    /// The one with the id Grok was started with, else the newest written in its folder since it started.
    static func grokFile(of session: Session, root: URL?) -> URL? {
        guard let root else { return nil }
        if let id = grokID(session) { return PiHistory.grokFile(id: id, root: root) }
        return PiHistory.newestGrok(cwd: session.cwd, since: session.createdAt, root: root)
    }

    /// Antigravity isn't told an id. It holds its chat's database open, and its subagents' too. One that has ended
    /// (`open` is nil) left the newest written in its folder since it started.
    static func antigravityFile(of session: Session, open: [URL]?) -> URL? {
        func written(_ url: URL) -> Date { FileManager.default.modified(url.path) ?? .distantPast }
        let all = open ?? AgentDatabases.files("antigravity", changedSince: session.createdAt)
        return all.sorted { written($0) > written($1) }.first {
            AntigravityChat.isMain($0, cwd: open == nil ? session.cwd : nil)
        }
    }

    private static func openDatabases(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.contains("/antigravity-cli/conversations/") && $0.hasSuffix(".db") }
    }

    private static func grokID(_ session: Session) -> String? {
        let argv = Array(session.argv.prefix { $0 != "--" })
        let flag = argv.lastIndex { ["--session-id", "--resume"].contains($0) }
        return flag.flatMap { $0 + 1 < argv.count ? UUID(uuidString: argv[$0 + 1]) : nil }?.uuidString.lowercased()
    }

    /// Reads the end of Grok's updates on a host, by the id Kelp started it with.
    static func grokTailScript(_ session: Session, then: String? = nil) -> String? {
        grokID(session).map { id in
            [
                #"set -- "${GROK_HOME:-$HOME/.grok}"/sessions/*/\#(id)/updates.jsonl"#,
                #"[ "$#" -eq 1 ] && [ -f "$1" ] || exit 0"#,
                #"tail -c \#(remoteTailBytes) < "$1""# + (then.map { " | " + $0 } ?? "")
            ].joined(separator: "\n")
        }
    }
}
