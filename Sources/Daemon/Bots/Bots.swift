import AgentData
import Agents
import Core
import Foundation
import GRDB
import os

/// The user's OpenBot bots in Kelp. A bot's chat is a session as any agent's, so its card, its news, the phone and
/// Overview have nothing of their own for it. The bot runs in OpenBot: kelpd looks at what it does there and tells the
/// session as an agent's hooks would (`settle`), and what is typed into the session goes to OpenBot (`say`). The
/// session's own program does nothing but keep its place.
final class Bots: Sendable {
    static let every: TimeInterval = 1

    struct State {
        /// What the last look found, and OpenBot's files as they were then; nil before the first.
        var looks: [OpenBot.Look]?, version: String?
        /// Whether OpenBot runs and lets programs in.
        var open = false
        /// What there was to see when the last look began: OpenBot's files and its door. nil: look again anyway.
        var saw: String?
        var next = Date.distantPast, looking = false
        /// A bot works, or waits for an answer: what it asks is seen only by asking.
        var busy = false
        /// The ask each chat shows, by session.
        var shown: [String: BotAsk] = [:]
        /// Asks answered here, which OpenBot may list a moment longer, and those it takes an answer to in its own
        /// window only.
        var answered: Set<String> = [], refused: Set<String> = []
        /// By bot: the sends under way, and how many there were. What a look read before one of them is out of date.
        var sending: [String: Int] = [:], sends: [String: Int] = [:]
        /// By session: the last send, which the next one waits for.
        var line: [String: Task<Void, Never>] = [:]
        /// By bot: the last turn its chat told of, kept over restarts. nil till it is read.
        var told: [String: String]?
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    let http = OpenBotAPI.connection()
    /// Starts OpenBot with no window. A test puts its own in the place.
    let launch = OSAllocatedUnfairLock<@Sendable () -> Void>(initialState: Bots.launchOpenBot)

    /// What the window shows of them; nil before the first look.
    var event: BotsEvent? {
        state.withLock { state in state.looks.map { BotsEvent(bots: $0.map(\.bot), open: state.open) } }
    }

    var topic: Watches.Topic { Watches.Topic { [self] _ in (event.flatMap(Watches.line), nil) } }

    func api(_ sessions: Sessions) -> OpenBotAPI {
        OpenBotAPI(root: sessions.agentUsage.conversations.openBot.withLock { $0 }, http: http)
    }

    /// Looks when there may be something new, once a second at most. Runs on the ticker, where it costs a few `stat`s.
    func tick(_ sessions: Sessions, now: Date = Date()) {
        let root = api(sessions).root, door = root.appendingPathComponent("automation/url").path
        let sees = "\(OpenBot.version(of: root)) \(FileManager.default.modified(door)?.timeIntervalSince1970 ?? 0)"
        let due = state.withLock { state -> Bool in
            guard !state.looking, now >= state.next, state.busy || state.saw != sees else { return false }
            (state.looking, state.saw, state.next) = (true, sees, now.addingTimeInterval(Self.every))
            return true
        }
        guard due else { return }
        Task { [self] in
            do { try await look(sessions) } catch { Log.session.notice("looking at the bots: \(error)") }
            state.withLock { $0.looking = false }
        }
    }

    /// Reads what every bot does and asks, and brings the chats to it.
    func look(_ sessions: Sessions) async throws {
        let api = api(sessions), version = OpenBot.version(of: api.root)
        let (sends, known) = state.withLock { ($0.sends, $0.version == version ? $0.looks : nil) }
        var read = known
        if read == nil { read = try await sessions.offloads.run { OpenBot.looks(in: api.root) } }
        guard let looks = read else {
            // OpenBot was writing it, or it isn't the database Kelp knows. What was known stays till a later look.
            return state.withLock { ($0.saw, $0.next) = (nil, Date().addingTimeInterval(5)) }
        }
        var asks: [String: [BotAsk]] = [:], open = api.door != nil, silent: Set<String> = []
        for bot in looks.map(\.bot) where open {
            do { asks[bot.id] = try await api.asks(bot) } catch is OpenBotAPI.Closed { open = false } catch {
                silent.insert(bot.id)   // too busy to answer: its chat stays as it is
                Log.session.notice("asking what \(bot.id, privacy: .public) waits for: \(error)")
            }
        }
        if !open { asks = [:] }
        let listed = Set(asks.values.joined().map(\.id)), bots = looks.map(\.bot)
        let was = state.withLock { [open] state -> (bots: [Bot]?, open: Bool) in
            defer {
                (state.looks, state.version, state.open) = (looks, version, open)
                state.busy = open && (looks.contains(where: \.works) || !listed.isEmpty)
                state.answered.formIntersection(listed)
                state.refused.formIntersection(listed)
            }
            return (state.looks?.map(\.bot), state.open)
        }
        if was.bots != bots || was.open != open {
            sessions.watches.touched(.init(topic: .bots, key: ""), tag: UUID().uuidString)
        }
        try await sessions.offloads.run { [self, asks, open, silent] in
            for look in looks where !silent.contains(look.bot.id) {
                let id = look.bot.id
                sessions.wakeLocks.withLock(look.bot.agent) {
                    let (current, answered) = state.withLock {
                        (($0.sending[id] ?? 0) == 0 && $0.sends[id] == sends[id], $0.answered)
                    }
                    guard current else { return }
                    Log.session.attempt("bringing \(id)'s chat up to date") {
                        let ask = asks[id]?.first { !answered.contains($0.id) }
                        try settle(look, asks: ask, open: open, sessions)
                    }
                }
            }
            if was.bots?.allSatisfy({ bot in bots.contains { $0.id == bot.id } }) != true {
                try leave(bots.map(\.agent), sessions)
            }
        }
    }

    /// Brings a bot's chat to what the bot does now. A chat that is where it should be isn't touched, and one there is
    /// no need for isn't started. Runs under the bot's lock (`wakeLocks`, by its agent), as whatever else changes it.
    private func settle(_ look: OpenBot.Look, asks: BotAsk?, open: Bool, _ sessions: Sessions) throws {
        let bot = look.bot, works = open && look.works, now = look.last?.id ?? ""
        let told = state.withLock { state in
            if state.told == nil {
                state.told =
                    sessions.store.look("the bots' last turns") {
                        try $0.daemonState(Self.toldKey, as: [String: String].self)
                    } ?? [:]
            }
            return state.told?[bot.id]
        }
        // What a bot did before it was first seen is no news.
        let news = told != nil && told != now, record = try session(of: bot.agent, sessions)
        defer { if told == nil || news && asks == nil && !works { tell(now, of: bot.id, sessions) } }
        if let record {
            if !record.titleManual, record.title != bot.name {
                try sessions.edit(record.id) { $0.title = bot.name }
            }
            // Read in OpenBot is read here.
            if look.seen, record.unread, !news, [.done, .paused].contains(record.status) {
                try sessions.setUnread(record.id, false)
            }
        }
        let status = record?.status ?? .idle
        guard asks != nil || works || news || status == .working || status == .waiting else { return }
        let chat = try live(bot, in: look.folder, sessions), id = chat.snapshot.id
        let shown = state.withLock { $0.shown[id] }
        if let asks, asks.id == shown?.id, status == .waiting { return chat.state.withLock { $0.heard() } }
        if status == .waiting { try over(id, sessions) }
        if let asks { return try show(asks, of: bot, in: id, sessions) }
        let working = chat.snapshot.status == .working
        if works {
            if working { chat.state.withLock { $0.heard() } } else { try hook(.working, id, sessions) }
        } else if news, let last = look.last {
            if !working { try hook(.working, id, sessions) }
            if last.failure != nil || last.answer != nil && !look.seen {
                try hook(.done, id, sessions, failed: last.failure)
            } else {
                chat.overrideStatus(.idle)
            }
        } else if working, open {
            chat.overrideStatus(.idle)   // what it was sent was taken back in OpenBot
        } else if working {
            try hook(.done, id, sessions, failed: "OpenBot was closed before \(bot.name) finished")
        }
    }

    static let toldKey = "bots.told"
    private func tell(_ turn: String, of bot: String, _ sessions: Sessions) {
        let all = state.withLock { state in
            state.told?[bot] = turn
            return state.told
        }
        Log.store.attempt("keeping the bots' last turns") { try sessions.store.setDaemonState(Self.toldKey, all) }
    }

    /// Says to a bot's chat what an agent's hook would.
    func hook(_ event: HookEvent, _ id: String, _ sessions: Sessions, failed: String? = nil) throws {
        let failure = failed.map {
            JSONValue.object(["notification_type": "stop_failure", "message": .string($0)])
        }
        let name = event == .done ? failed == nil ? "Stop" : "StopFailure" : "UserPromptSubmit"
        _ = try SessionHook(
            id: id, event: event.rawValue, notification: failure, hookName: name,
            at: ProcessInfo.processInfo.systemUptime
        ).handle(sessions)
    }

    /// The question a chat shows was answered, wherever that was, and its bot goes on.
    func over(_ id: String, _ sessions: Sessions) throws {
        state.withLock { $0.shown[id] = nil }
        _ = try SessionHook(
            id: id, event: HookEvent.command.rawValue, hookName: "PostToolBatch",
            at: ProcessInfo.processInfo.systemUptime
        ).handle(sessions)
        try hook(.working, id, sessions)
    }
}

// The chats themselves.
extension Bots {
    /// The bot's chat, running or paused. One that another agent handed it work in is that agent's child, not this.
    private func session(of agent: String, _ sessions: Sessions) throws -> Session? {
        func own(_ session: Session) -> Bool {
            session.agent == agent && session.parent == nil && session.status != .exited
        }
        return try sessions.live.all.lazy.map(\.snapshot).first(where: own)
            ?? sessions.store.botChats().first(where: own)
    }

    /// The bot's chat, started or woken when it doesn't run.
    private func live(_ bot: Bot, in folder: String?, _ sessions: Sessions) throws -> LiveSession {
        if let there = try session(of: bot.agent, sessions) { return try sessions.liveSession(there.id) }
        var launch = Sessions.Launch()
        (launch.title, launch.titleIsAuto) = (bot.name, true)
        let place = folder.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? NSHomeDirectory()
        let made = try sessions.spawn(cwd: place, manifest: .bot(bot.agent), worktreeId: nil, launch)
        return try sessions.liveSession(made.id)
    }

    /// The chat of the bot `id`: there is one, whoever starts it, and it is the user's.
    func open(_ id: String, for new: SessionCreate, _ sessions: Sessions) throws -> Session {
        guard Sessions.asker == nil, new.parent == nil else {
            throw RPCError.invalidParams("A bot's chat is the user's: an agent can't start one.")
        }
        guard let look = state.withLock({ $0.looks?.first { $0.bot.id == id } }) else {
            throw RPCError.invalidParams("OpenBot has no bot \(id) that programs on this Mac may talk to.")
        }
        let chat = try sessions.wakeLocks.withLock(look.bot.agent) { try live(look.bot, in: look.folder, sessions) }
        if let prompt = new.prompt { try chat.submit(prompt, enter: new.draft != true) }
        return chat.snapshot
    }

    /// Ends the chats of bots that are gone, or whose switch the user turned off in OpenBot: Kelp reads them no more.
    private func leave(_ agents: [String], _ sessions: Sessions) throws {
        sessions.discard(try sessions.store.botChats().filter { !agents.contains($0.agent ?? "") })
    }
}

extension Store {
    /// Every session a bot answers in.
    fileprivate func botChats() throws -> [Session] {
        try db.read { try Session.filter(Column("agent").like("openbot:%")).order(Column("createdAt")).fetchAll($0) }
    }
}

extension AgentManifest {
    /// What a bot's chat runs: a program that waits and prints nothing. The status comes from kelpd (`Bots`), as an
    /// agent's comes from its hooks.
    static func bot(_ agent: String) -> AgentManifest {
        AgentManifest(id: agent, name: "OpenBot", command: "/bin/cat", hooks: .herdr)
    }
}
