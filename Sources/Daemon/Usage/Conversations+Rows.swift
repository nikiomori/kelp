import AgentData
import Agents
import Core
import Foundation

extension Conversations {
    /// The chat `session` has with the bot. A job's is the part of it that is the job's, once something was sent.
    private func botChat(_ bot: String, of session: Session) -> URL? {
        let chat = botChats()[bot]
        guard session.parent != nil else { return chat }
        let sent = botJobs.withLock { $0.first { $0.session == session.id }?.sent } ?? []
        return sent.isEmpty ? nil : chat.flatMap { OpenBotChat.job($0, sent: sent) }
    }

    /// Every bot's chat, read anew only when OpenBot's files changed: the read copies its whole database, and a chat on
    /// screen asks every few seconds.
    private func botChats() -> [String: URL] {
        let root = openBot.withLock { $0 }, version = root.path + " " + OpenBot.version(of: root)
        if let known = botChatsRead.withLock({ $0.version == version ? $0.chats : nil }) { return known }
        guard let found = OpenBot.found(in: root) else { return [:] }
        let chats = Dictionary(found.looks.map { ($0.bot.id, $0.chat) }) { first, _ in first }
        botChatsRead.withLock { $0 = (version, chats) }
        return chats
    }

    /// The file the chat view and the phone read `session`'s conversation from: `conversationFile`, and the ones only
    /// `ChatLines` can read (Grok's updates, Copilot's events, Droid's and Qwen Code's lines, and the databases of
    /// Antigravity, OpenCode, Kilo, Crush, Cursor and OpenBot).
    func chatFile(of session: Session, live: LiveSession?) -> URL? {
        switch session.agent {
        case "grok": Self.grokFile(of: session, root: UsageFormat.grok.defaultRoot)
        case "antigravity":
            Self.antigravityFile(of: session, open: live.map { _ in Self.openDatabases(pid: session.pid) })
        case "copilot": Self.copilotFile(of: session, held: live.map { _ in Self.heldChats(pid: session.pid) })
        case "opencode", "kilo":
            // Kilo has a database for each release channel, and the one it uses is written to.
            AgentDatabases.files(session.agent ?? "", changedSince: .distantPast).max {
                Self.written($0) < Self.written($1)
            }
            .flatMap { Self.openCodeChat(of: session, shown: live?.transcriptPath, in: $0) }
        case "droid", "qwen":
            live?.transcriptPath.map { URL(fileURLWithPath: $0) }
                ?? Self.newestChat(of: session, root: Self.chatRoot(session.agent))
        case "crush": Self.crushChat(of: session)
        case "cursor": Self.cursorFile(of: session, open: live.map { _ in Self.openCursorChats(pid: session.pid) })
        default:
            if let bot = session.bot {
                botChat(bot, of: session)
            } else {
                conversationFile(of: session, live: live)
            }
        }
    }

    /// The conversation `session`'s argv names, once it was opened again in it (`ChatReopening`).
    private static func named(_ session: Session) -> String? {
        AgentTuning(agent: session.agent)?.conversation(in: session.argv)
    }

    /// The conversation a running agent is in, as its own option takes it (`AgentTuning`). nil when nothing says it for
    /// sure: the newest in the folder may be another chat's.
    func conversation(of session: Session, live: LiveSession) -> String? {
        let named = Self.named(session)
        switch session.agent.flatMap(AgentTuning.init(agent:)) {
        case .codex:
            let id = Self.openRollout(pid: session.pid)?.deletingPathExtension().lastPathComponent.suffix(36)
            return id.flatMap { UUID(uuidString: String($0)) }?.uuidString.lowercased() ?? named
        case .antigravity:
            return chatFile(of: session, live: live)?.deletingPathExtension().lastPathComponent ?? named
        case .copilot, .cursor:
            return chatFile(of: session, live: live)?.deletingLastPathComponent().lastPathComponent ?? named
        case .grok: return chatFile(of: session, live: live) == nil ? nil : Self.grokID(session)
        case .pi, .omp: return conversationFile(of: session, live: live)?.path ?? named
        case .qwen:
            return live.transcriptPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                ?? named
        case nil: return nil
        }
    }

    private static func written(_ url: URL) -> Date {
        [url.path, url.path + "-wal"].compactMap(FileManager.default.modified).max() ?? .distantPast
    }

    private static func chatRoot(_ agent: String?) -> URL? {
        agent == "qwen"
            ? UsageFormat.qwen.defaultRoot : AgentHome.dir("droid")?.appendingPathComponent("sessions")
    }

    /// The one Qwen Code was opened again in, else the newest it or Droid wrote in the session's folder since it
    /// started, for one whose hooks haven't named its file. They keep a folder for each project, and Qwen Code its
    /// chats in one inside.
    static func newestChat(of session: Session, root: URL?) -> URL? {
        guard let root else { return nil }
        let fm = FileManager.default, cwd = Paths.real(session.cwd) ?? session.cwd
        return fm.items(in: root).flatMap { fm.items(in: $0) + fm.items(in: $0.appendingPathComponent("chats")) }
            .filter { $0.pathExtension == "jsonl" }
            .filter { file in
                named(session).map { file.deletingPathExtension().lastPathComponent == $0 }
                    ?? (written(file) >= session.createdAt)
            }
            .sorted { written($0) > written($1) }
            .first { DroidChat.folder($0).map { Paths.real($0) ?? $0 } == cwd }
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

    /// Copilot holds a file of its own open in its chat's folder. One that has ended (`held` is nil) left the newest
    /// written in its folder since it started.
    static func copilotFile(of session: Session, held: [URL]?, root: URL? = AgentHome.dir("copilot")) -> URL? {
        if let held {
            let file = held.first?.deletingLastPathComponent().appendingPathComponent(CopilotChat.file)
            return file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        }
        func written(_ url: URL) -> Date { FileManager.default.modified(url.path) ?? .distantPast }
        func real(_ path: String) -> String { Paths.real(path) ?? path }
        let chats = root.map { FileManager.default.items(in: $0.appendingPathComponent("session-state")) } ?? []
        return chats.map { $0.appendingPathComponent(CopilotChat.file) }
            .filter { written($0) >= session.createdAt }.sorted { written($0) > written($1) }
            .first { CopilotChat.folder($0).map(real) == real(session.cwd) }
    }

    private static func heldChats(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.contains("/session-state/") && $0.hasSuffix(".hold") }
    }

    /// Cursor holds its chat's database open, and its subagents' too. One that has ended (`open` is nil) left the one
    /// it was opened again in, else the newest written in its folder since it started.
    static func cursorFile(
        of session: Session, open: [URL]?, root: URL? = AgentHome.dir("cursor")?.appendingPathComponent("chats")
    ) -> URL? {
        if let open { return open.first(where: CursorChat.isMain) }
        return root.flatMap {
            CursorChat.newest(cwd: session.cwd, since: session.createdAt, named: named(session), in: $0)
        }
    }

    private static func openCursorChats(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.contains("/chats/") && $0.hasSuffix("/" + CursorChat.file) }
    }

    /// The chat OpenCode's window shows, which Kelp's plugin names at each turn. Before the first, one that goes on
    /// with the latest chat shows that, and a new one has none.
    static func openCodeChat(of session: Session, shown: String?, in db: URL) -> URL? {
        if let shown { return OpenCodeChat.url(shown, in: db) }
        let goesOn = !Set(session.argv).isDisjoint(with: ["--continue", "-c"])
        return OpenCodeChat.newest(cwd: session.cwd, since: goesOn ? .distantPast : session.createdAt, in: db)
    }

    /// Crush doesn't say which chat it shows, so this is the one last written to in its project since it started.
    /// Limit: two in one project both show the newer chat.
    static func crushChat(of session: Session, root: URL = CrushChat.root) -> URL? {
        let goesOn = !Set(session.argv).isDisjoint(with: ["--continue", "-C"])
        return CrushChat.newest(
            since: goesOn ? .distantPast : session.createdAt, in: CrushChat.database(cwd: session.cwd, root: root))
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
