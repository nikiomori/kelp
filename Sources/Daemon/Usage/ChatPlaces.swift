import AgentData
import Core
import CoreDatabases
import Foundation

/// A chat with an agent as it lies on this Mac.
struct ChatPlace: Sendable {
    struct Facts: Sendable { var folder: String, title = "" }

    /// `id` is what the agent's own option calls it (`resumeIdFlag`).
    let agent: String, id: String, file: URL
    /// When it was last written to, and what changes whenever it is.
    let at: Date, stamp: String
    /// What it says of itself, which takes a look into its file. nil for one that nobody had: a subagent's, a script's.
    let facts: @Sendable () -> Facts?

    /// One in a file of its own. nil when there is no such file.
    init?(_ agent: String, _ file: URL, _ facts: @escaping @Sendable (URL) -> Facts?) {
        guard let id = Conversations.id(of: file, agent) else { return nil }
        stamp = ChatFile.version(of: file)
        guard !stamp.isEmpty else { return nil }
        (self.agent, self.id, self.file, at) = (agent, id, file, Conversations.written(file))
        self.facts = { facts(file) }
    }

    /// One of those in a database.
    init?(_ agent: String, _ chat: ListedChat) {
        guard let id = Conversations.id(of: chat.file, agent) else { return nil }
        (self.agent, self.id, file, at) = (agent, id, chat.file, chat.at)
        stamp = "\(chat.at.timeIntervalSince1970)"
        facts = { Facts(folder: chat.folder, title: chat.title) }
    }
}

extension Conversations {
    /// Every chat on this Mac of the agents whose chats Kelp reads.
    /// Limit: a chat on a host isn't among them, its file isn't here.
    func places() -> [ChatPlace] {
        let fm = FileManager.default, roots = roots()
        let claude = roots.claude.flatMap(fm.items).flatMap(fm.items).filter(UsageFormat.claude.reads).compactMap {
            ChatPlace(Session.claudeAgent, $0) {
                ClaudeHistory.isScripted($0)
                    ? nil : ClaudeHistory.info($0).map { ChatPlace.Facts(folder: $0.cwd, title: $0.title) }
            }
        }
        let codex = roots.codex.flatMap(CodexHistory.rollouts).compactMap {
            ChatPlace(Session.codexAgent, $0) {
                CodexHistory.isChild($0) || CodexHistory.isScripted($0)
                    ? nil : CodexHistory.info($0).map { ChatPlace.Facts(folder: $0.cwd, title: $0.title) }
            }
        }
        return claude + codex + otherPlaces.withLock { $0 }()
    }

    /// Those of all but Claude Code and Codex, whose folders come with account profiles.
    @Sendable static func placesOfOthers() -> [ChatPlace] {
        let hermes = AgentHome.dir("hermes").map { root in
            [root] + FileManager.default.items(in: root.appendingPathComponent("profiles"))
        }
        let openCode = ["opencode", "kilo"].flatMap { agent in
            AgentDatabases.files(agent, changedSince: .distantPast).flatMap(OpenCodeChat.chats).compactMap {
                ChatPlace(agent, $0)
            }
        }
        return placesInFiles() + openCode + CrushChat.chats().compactMap { ChatPlace("crush", $0) }
            + (hermes ?? []).map { $0.appendingPathComponent(HermesChat.file) }.flatMap(HermesChat.chats).compactMap {
                ChatPlace("hermes", $0)
            }
    }

    /// Those that lie each in a file of its own, under `home` or where `env` moves an agent's folder.
    static func placesInFiles(
        env: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()
    ) -> [ChatPlace] {
        let fm = FileManager.default
        func inside(_ agent: String, _ folder: String, deep: Int) -> [URL] {
            let root = AgentHome.dir(agent, env: env, home: home)?.appendingPathComponent(folder)
            return (0..<deep).reduce([root].compactMap(\.self)) { folders, _ in folders.flatMap(fm.items) }
        }
        func files(_ agent: String, _ files: [URL], in folder: @escaping @Sendable (URL) -> String?) -> [ChatPlace] {
            files.compactMap { ChatPlace(agent, $0) { folder($0).map { ChatPlace.Facts(folder: $0) } } }
        }
        func chats(_ agent: String, _ folder: String, deep: Int, _ file: String) -> [URL] {
            inside(agent, folder, deep: deep).map { $0.appendingPathComponent(file) }
        }
        let grok = files("grok", chats("grok", "sessions", deep: 2, "updates.jsonl")) {
            let said = UsageFormat.grok.start($0)
            return said["skip"] == nil ? said["cwd"] : nil
        }
        // Their first line has the folder.
        let lines = ["pi", "omp"].flatMap {
            files($0, inside($0, "sessions", deep: 2).filter(UsageFormat.pi.reads), in: DroidChat.folder)
        }
        let qwen = inside("qwen", "projects", deep: 1).map { $0.appendingPathComponent("chats") }
        let inProjects =
            files(
                "qwen",
                (qwen + qwen.map { $0.appendingPathComponent("archive") }).flatMap(fm.items)
                    .filter(UsageFormat.qwen.reads), in: DroidChat.folder)
            + files(
                "droid", inside("droid", "sessions", deep: 2).filter { $0.pathExtension == "jsonl" },
                in: DroidChat.folder)
        let inFolders =
            files("copilot", chats("copilot", "session-state", deep: 1, CopilotChat.file), in: CopilotChat.folder)
            + files("cursor", chats("cursor", "chats", deep: 2, CursorChat.file), in: CursorChat.folder)
            + files("muse", chats("muse", "sessions", deep: 4, MuseChat.file), in: MuseChat.folder)
            + files("fx", chats("fx", "sessions/v2", deep: 1, FxChat.file), in: FxChat.folder)
        let antigravity = files(
            "antigravity", inside("antigravity", "conversations", deep: 1).filter { $0.pathExtension == "db" },
            in: AntigravityChat.folder)
        return grok + lines + inProjects + inFolders + antigravity
    }
}
