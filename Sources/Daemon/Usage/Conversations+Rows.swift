import AgentData
import Agents
import Core
import CoreDatabases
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

    /// The file `session`'s agent keeps its conversation in. Claude Code, pi and Grok start with its id, and others say
    /// which it is as they run (a file they hold open, a hook) or in their argv (`named`). When nothing says it, it is
    /// the first begun in its folder since it started that no other chat names.
    func chatFile(of session: Session, live: LiveSession?) -> URL? {
        chatFile(of: session, live: live, among: others(session)) { file(of: $0, live: $1, $2) }
    }

    /// `chatFile` by the `others` of its agent and by `find`, which looks up the file of one of them.
    func chatFile(
        of session: Session, live: LiveSession?, among others: @autoclosure () -> [Session],
        _ find: (Session, LiveSession?, Pick?) -> URL?
    ) -> URL? {
        func file(_ pick: Pick?) -> URL? { find(session, live, pick) }
        guard Self.named(session) == nil else { return file(nil) }
        let goesOn = AgentManifest.presets.first { $0.id == session.agent }?.goesOn(session.argv) == true
        if goesOn, live != nil { return file(.latest()) }   // it opened that one, whichever chat's it is
        let said =
            !session.title.isEmpty || live?.state.withLock { !$0.lastSent.isEmpty } == true
            || live == nil && wasTold(session)
        guard said else { return file(nil) }   // what began in its folder since it started is another chat's
        let others = others(), named = Set(others.compactMap(Self.named))
        // One that an older Kelp restarted (`was`) went on with one from before it.
        if !goesOn || session.was == nil {
            // The terminal an agent was typed into is older than the agent.
            let typed = session.typed == nil ? nil : live?.state.withLock { $0.started }
            let first = file(.first(since: typed ?? session.conversationSince, but: named))
            if first != nil || !goesOn { return first }
        }
        // What another chat would take by that rule stays that one's.
        let beside = others.filter {
            $0.cwd == session.cwd && Self.named($0) == nil && !$0.title.isEmpty && $0.was == nil
        }
        let theirs = beside.compactMap { chat in
            find(chat, nil, .first(since: chat.conversationSince, but: named)).flatMap { Self.id(of: $0, chat.agent) }
        }
        return file(.latest(but: named.union(theirs)))
    }

    /// Whether something was typed into the agent of a chat that sleeps, in words too short to name the chat.
    private func wasTold(_ session: Session) -> Bool {
        store.look("what \(session.id) is owed") { try $0.owed(session.id) }?.contains(where: \.typed) == true
    }

    /// Which of its agent's conversations in its folder a chat takes when nothing names its own: none of `but`.
    enum Pick {
        /// The first begun since then: a chat's own begins with its first message.
        case first(since: Date, but: Set<String> = [])
        /// The one last written to: "the latest here", for a chat told to go on with that.
        case latest(but: Set<String> = [])
    }

    /// The other chats of its agent, when that isn't told whose conversation is whose.
    private func others(_ session: Session) -> [Session] {
        guard let agent = session.agent, Self.found.contains(agent) else { return [] }
        let all = store.look("\(agent)'s chats") { try $0.sessions(of: agent) } ?? []
        return all.filter { $0.id != session.id }
    }

    func file(of session: Session, live: LiveSession?, _ pick: Pick?) -> URL? {
        switch session.agent {
        case Session.claudeAgent: live.flatMap(transcript(of:)) ?? transcript(of: session)
        case Session.codexAgent: codexFile(of: session, live: live, pick)
        case "grok": Self.grokFile(of: session, runs: live != nil, root: UsageFormat.grok.defaultRoot)
        case "antigravity":
            Self.antigravityFile(of: session, open: live.map { _ in Self.openDatabases(pid: session.pid) }, pick)
        case "copilot": Self.copilotFile(of: session, held: live.map { _ in Self.heldChats(pid: session.pid) }, pick)
        case "opencode", "kilo":
            // Kilo has a database for each release channel, and the one it uses is written to.
            AgentDatabases.files(session.agent ?? "", changedSince: .distantPast).max {
                Self.written($0) < Self.written($1)
            }
            .flatMap { Self.openCodeChat(of: session, shown: live?.transcriptPath, pick, in: $0) }
        case "droid", "qwen":
            live?.transcriptPath.map { URL(fileURLWithPath: $0) }
                ?? Self.projectChat(of: session, pick, root: Self.chatRoot(session.agent))
        case "crush": Self.crushChat(of: session, pick)
        case "cursor":
            Self.cursorFile(of: session, open: live.map { _ in Self.openCursorChats(pid: session.pid) }, pick)
        case "muse": Self.museFile(of: session, open: live.map { _ in Self.openMuseChats(pid: session.pid) }, pick)
        case "fx": Self.fxFile(of: session, open: live.map { _ in Self.openFxChats(pid: session.pid) }, pick)
        case "hermes": Self.hermesChat(of: session, runs: live != nil, pick)
        default:
            if let bot = session.bot {
                botChat(bot, of: session)
            } else {
                live?.transcriptPath.map { URL(fileURLWithPath: $0) }
                    ?? Self.piFile(
                        of: session, runs: live != nil, pick,
                        root: session.agent.flatMap(UsageFormat.init).flatMap(\.defaultRoot))
            }
        }
    }

    /// The agents that aren't told which conversation is theirs as they start, and whose own Kelp can tell.
    static let found: Set = [
        Session.codexAgent, "omp", "antigravity", "copilot", "cursor", "qwen", "droid", "opencode", "kilo", "crush",
        "muse", "fx", "hermes"
    ]

    /// The conversation `session`'s argv names: the one it was in when its last turn ended
    /// (`SessionSetup.noteConversation`), or was opened again in.
    static func named(_ session: Session) -> String? {
        let flag = AgentManifest.presets.first { $0.id == session.agent }?.resumeIdFlag
        let argv = session.argv.prefix { $0 != "--" }
        guard let flag, let index = argv.lastIndex(of: flag), index + 1 < argv.count, !argv[index + 1].hasPrefix("-")
        else { return nil }
        return argv[index + 1]
    }

    /// The conversation a running agent is in, as its own option takes it (`resumeIdFlag`). nil when nothing says it:
    /// the newest in the folder may be another chat's. Only for Crush is it the one last written to.
    func conversation(of session: Session, live: LiveSession) -> String? {
        let file: URL?
        switch session.agent {
        case Session.codexAgent: file = Self.openRollout(pid: session.pid)
        case "qwen", "droid":
            file = live.transcriptPath.map { URL(fileURLWithPath: $0) }
            // The one /clear began is told at once, and can be opened once something was said in it.
            let isThere = file.map { FileManager.default.fileExists(atPath: $0.path) }
            if isThere == false, let own = Self.named(session) { return own }
        case "opencode", "kilo": file = live.transcriptPath.map { URL(fileURLWithPath: $0) }
        case "pi", "omp", "grok", "antigravity", "copilot", "cursor", "muse", "fx", "hermes":
            file = chatFile(of: session, live: live)
        case "crush":
            let database = CrushChat.database(cwd: session.cwd, root: CrushChat.root)
            file = CrushChat.newest(since: session.createdAt, in: database)
        default: return nil
        }
        return file.flatMap { Self.id(of: $0, session.agent) } ?? Self.named(session)
    }

    /// The conversation a chat that sleeps was in.
    func conversation(leftBy session: Session) -> String? {
        Self.named(session) ?? chatFile(of: session, live: nil).flatMap { Self.id(of: $0, session.agent) }
    }

    /// What an agent's own option calls the conversation in `file`.
    static func id(of file: URL, _ agent: String?) -> String? {
        let name = file.deletingPathExtension().lastPathComponent
        return switch agent {
        case Session.codexAgent: UUID(uuidString: String(name.suffix(36)))?.uuidString.lowercased()
        case "pi", "omp": file.path
        case "copilot", "cursor", "grok", "muse", "fx": file.deletingLastPathComponent().lastPathComponent
        default: file.fragment ?? name   // a row of a database, or a file of its own
        }
    }

    static func written(_ url: URL) -> Date {
        [url.path, url.path + "-wal"].compactMap(FileManager.default.modified).max() ?? .distantPast
    }

    private static func chatRoot(_ agent: String?) -> URL? {
        agent == "qwen"
            ? UsageFormat.qwen.defaultRoot : AgentHome.dir("droid")?.appendingPathComponent("sessions")
    }

    /// Which of `files`, an agent's chats each in a file of its own, was `session`'s: the one its argv names, or else
    /// what `pick` says of those begun in its `folder`. There may be thousands, so they are listed only when needed.
    static func left(
        by session: Session, _ files: @autoclosure () -> [URL], _ pick: Pick?,
        begun: (URL) -> Date? = { FileManager.default.created($0.path) }, folder: (URL) -> String?
    ) -> URL? {
        func real(_ path: String) -> String { Paths.real(path) ?? path }
        func id(_ file: URL) -> String { Self.id(of: file, session.agent) ?? "" }
        let cwd = real(session.cwd)
        func isHere(_ file: URL) -> Bool { folder(file).map(real) == cwd }
        if let named = named(session) { return files().first { id($0) == named && isHere($0) } }
        switch pick {
        case .first(let since, let others)?:
            let free = files().filter { !others.contains(id($0)) }.map { (file: $0, at: begun($0) ?? .distantPast) }
            // Codex says to the second when one began.
            return free.filter { $0.at > since - 1 }.sorted { $0.at < $1.at }.first { isHere($0.file) }?.file
        case .latest(let others)?:
            let free = files().filter { !others.contains(id($0)) }.map { (file: $0, at: written($0)) }
            return free.sorted { $0.at > $1.at }.first { isHere($0.file) }?.file
        case nil: return nil
        }
    }

    /// The conversation a running Codex has open, or else the one it left.
    private func codexFile(of session: Session, live: LiveSession?, _ pick: Pick?) -> URL? {
        if live != nil, let open = Self.openRollout(pid: session.pid) { return open }
        let named = Self.named(session)
        for root in roots().codex {
            let file =
                named.map { CodexHistory.rollout(id: $0, root: root) }
                ?? Self.left(by: session, CodexHistory.rollouts(root), pick, begun: CodexHistory.begun) {
                    CodexHistory.info($0)?.cwd
                }
            if let file { return file }
        }
        return nil
    }

    /// The chat of a Droid or a Qwen Code whose hooks haven't named its file. They keep a folder for each project, and
    /// Qwen Code its chats in one inside.
    static func projectChat(of session: Session, _ pick: Pick?, root: URL?) -> URL? {
        guard let root else { return nil }
        let fm = FileManager.default
        let all = fm.items(in: root).flatMap { fm.items(in: $0) + fm.items(in: $0.appendingPathComponent("chats")) }
        return left(by: session, all.filter { $0.pathExtension == "jsonl" }, pick, folder: DroidChat.folder)
    }

    /// The one written to last of those Grok has open: /new, /resume and its dashboard open more beside the one it was
    /// started with. Else that one, by its id, or the newest written in its folder since it started.
    /// Limit: in tmux, as on a host, it is the one Grok was started with.
    static func grokFile(of session: Session, runs: Bool = false, root: URL?) -> URL? {
        guard let root else { return nil }
        let open = runs ? openGrokChats(pid: session.pid, root: root) : []
        if let last = open.max(by: { written($0) < written($1) }) { return last }
        if let id = grokID(session) { return PiHistory.grokFile(id: id, root: root) }
        return PiHistory.newestGrok(cwd: session.cwd, since: session.createdAt, root: root)
    }

    /// Those with something said in them of the ones Grok notes as open in the terminal of `pid`.
    private static func openGrokChats(pid: Int32, root: URL) -> [URL] {
        let note = root.deletingLastPathComponent().appendingPathComponent("active_sessions.json")
        let files = FileManager.default
        guard let terminal = Subprocess.terminal(pid), let list = files.contents(atPath: note.path),
            let open = Log.session.attempt(
                "reading which chats Grok has open", { try JSONDecoder().decode([JSONValue].self, from: list) })
        else { return [] }
        return open.filter { $0["pid"]?.int.flatMap(pid_t.init(exactly:)).flatMap(Subprocess.terminal) == terminal }
            .compactMap { $0["session_id"]?.string.flatMap { PiHistory.grokFile(id: $0, root: root) } }
            .filter { files.fileExists(atPath: $0.path) }
    }

    /// Antigravity isn't told an id. It holds its chat's database open, and its subagents' too. `open` is nil for one
    /// that has ended.
    static func antigravityFile(
        of session: Session, open: [URL]?, _ pick: Pick? = nil,
        all: @autoclosure () -> [URL] = AgentDatabases.files("antigravity", changedSince: .distantPast)
    ) -> URL? {
        if let open { return open.sorted { written($0) > written($1) }.first { AntigravityChat.isMain($0) } }
        let place = named(session) == nil ? session.cwd : nil
        return left(by: session, all(), pick) { AntigravityChat.isMain($0, cwd: place) ? session.cwd : nil }
    }

    private static func openDatabases(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.contains("/antigravity-cli/conversations/") && $0.hasSuffix(".db") }
    }

    /// Copilot holds a file of its own open in its chat's folder. `held` is nil for one that has ended.
    static func copilotFile(
        of session: Session, held: [URL]?, _ pick: Pick? = nil, root: URL? = AgentHome.dir("copilot")
    ) -> URL? {
        if let held {
            let file = held.first?.deletingLastPathComponent().appendingPathComponent(CopilotChat.file)
            return file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        }
        let chats = root.map { FileManager.default.items(in: $0.appendingPathComponent("session-state")) } ?? []
        return left(
            by: session, chats.map { $0.appendingPathComponent(CopilotChat.file) }, pick, folder: CopilotChat.folder)
    }

    private static func heldChats(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.contains("/session-state/") && $0.hasSuffix(".hold") }
    }

    /// Cursor holds its chat's database open, and its subagents' too. `open` is nil for one that has ended.
    static func cursorFile(
        of session: Session, open: [URL]?, _ pick: Pick? = nil,
        root: URL? = AgentHome.dir("cursor")?.appendingPathComponent("chats")
    ) -> URL? {
        if let open { return open.first(where: CursorChat.isMain) }
        let fm = FileManager.default, chats = root.map { fm.items(in: $0).flatMap(fm.items) } ?? []
        return left(
            by: session, chats.map { $0.appendingPathComponent(CursorChat.file) }, pick, folder: CursorChat.folder)
    }

    private static func openCursorChats(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.contains("/chats/") && $0.hasSuffix("/" + CursorChat.file) }
    }

    /// Muse holds its chat's log open, and the one from before a /clear or a /rewind beside it: its own is the one
    /// written to last. `open` is nil for one that has ended.
    static func museFile(
        of session: Session, open: [URL]?, _ pick: Pick? = nil,
        root: URL? = AgentHome.dir("muse")?.appendingPathComponent("sessions")
    ) -> URL? {
        if let open { return open.max { written($0) < written($1) } }
        // In a folder for each year, month and day.
        let fm = FileManager.default
        let chats = (0..<4).reduce([root].compactMap(\.self)) { folders, _ in folders.flatMap(fm.items) }
        return left(
            by: session, chats.map { $0.appendingPathComponent(MuseChat.file) }, pick, folder: MuseChat.folder)
    }

    static func openMuseChats(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.hasSuffix("/" + MuseChat.file) && !MuseChat.isHelper($0) }
    }

    /// fx holds its chat's log open, and beside it those of the agents that it started. `open` is nil for one that has
    /// ended.
    static func fxFile(
        of session: Session, open: [URL]?, _ pick: Pick? = nil,
        root: URL? = AgentHome.dir("fx")?.appendingPathComponent("sessions/v2")
    ) -> URL? {
        if let open { return open.max { written($0) < written($1) } }
        let chats = root.map(FileManager.default.items) ?? []
        return left(by: session, chats.map { $0.appendingPathComponent(FxChat.file) }, pick, folder: FxChat.folder)
    }

    static func openFxChats(pid: Int32) -> [URL] {
        openFiles(pid: pid) { $0.hasSuffix("/" + FxChat.file) }.filter { FxChat.folder($0) != nil }
    }

    /// The chat OpenCode's window shows, which Kelp's plugin names at each turn.
    static func openCodeChat(of session: Session, shown: String?, _ pick: Pick? = nil, in db: URL) -> URL? {
        if let shown = shown ?? named(session) { return OpenCodeChat.url(shown, in: db) }
        return switch pick {
        case .first(let since, let others)?: OpenCodeChat.first(cwd: session.cwd, since: since, but: others, in: db)
        case .latest(let others)?: OpenCodeChat.newest(cwd: session.cwd, but: others, in: db)
        case nil: nil
        }
    }

    /// Crush doesn't say which chat it shows.
    /// Limit: beside another new one it may show that one's chat until its first turn is over, and a chat opened inside
    /// Crush shows once a turn in it is over.
    static func crushChat(of session: Session, _ pick: Pick?, root: URL = CrushChat.root) -> URL? {
        let database = CrushChat.database(cwd: session.cwd, root: root)
        if let named = named(session) { return CrushChat.url(named, in: database) }
        return switch pick {
        case .first(let since, let others)?: CrushChat.first(since: since, but: others, in: database)
        case .latest(let others)?: CrushChat.newest(since: .distantPast, but: others, in: database)
        case nil: nil
        }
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
