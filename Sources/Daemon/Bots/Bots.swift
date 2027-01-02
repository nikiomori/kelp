import AgentData
import Agents
import Core
import Foundation
import GRDB
import os

/// The user's OpenBot bots in Kelp. A bot's chat is a session as any agent's, so its card, its news, the phone and
/// Overview have nothing of their own for it. The bot runs in OpenBot: kelpd looks at what it does there and tells the
/// session as an agent's hooks would (`settle`), and what is typed into the session goes to OpenBot (`say`). The
/// session's own program does nothing but keep its place. A job an agent gives a bot is a session too, that agent's
/// child: it shows what was asked there and what came of it, and the bot's own chat has no news of it.
final class Bots: Sendable {
    static let every: TimeInterval = 1

    struct State {
        /// What the last look found, and OpenBot's files as they were then; nil before the first.
        var found: OpenBot.Found?, version: String?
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
        /// nil till it is read.
        var kept: Kept?
    }
    /// What is kept over restarts.
    struct Kept: Codable {
        /// The last turn told of, by bot for its own chat and by session for a job.
        var told: [String: String] = [:]
        /// Every job, oldest first, those whose chat is closed too: what they ran is no news of the bot's own chat.
        /// Limit: the last 500. A bot asked for more than that since its own chat last ran shows an old one as news.
        var jobs: [OpenBot.Job] = []
        static let most = 500
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    let http = OpenBotAPI.connection()
    /// Starts OpenBot with no window. A test puts its own in the place.
    let launch = OSAllocatedUnfairLock<@Sendable () -> Void>(initialState: Bots.launchOpenBot)

    /// What the window shows of them; nil before the first look.
    var event: BotsEvent? {
        state.withLock { state in
            state.found.map {
                BotsEvent(bots: $0.looks.map(\.bot), open: state.open, others: $0.others, busy: $0.busy)
            }
        }
    }

    var topic: Watches.Topic { Watches.Topic { [self] _ in (event.flatMap(Watches.line), nil) } }

    func api(_ usage: AgentUsage) -> OpenBotAPI {
        OpenBotAPI(root: usage.conversations.openBot.withLock { $0 }, http: http)
    }

    /// Looks when there may be something new, once a second at most. Runs on the ticker, where it costs a few `stat`s.
    func tick(_ sessions: Sessions, now: Date = Date()) {
        let root = api(sessions.agentUsage).root, door = root.appendingPathComponent("automation/url").path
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
        let api = api(sessions.agentUsage)
        var version = OpenBot.version(of: api.root)
        // The sends before the jobs: a message that turns out to be a job's in between makes this look out of date.
        let (sends, known) = state.withLock { [version] in ($0.sends, $0.version == version ? $0.found : nil) }
        let jobs = kept(sessions).jobs
        var read = known
        if read == nil { read = try await sessions.offloads.run { OpenBot.found(in: api.root, jobs: jobs) } }
        var asks: [String: [BotAsk]] = [:], open = api.door != nil, silent: Set<String> = []
        for bot in read?.looks.map(\.bot) ?? [] where open {
            do { asks[bot.id] = try await api.asks(bot) } catch is OpenBotAPI.Closed { open = false } catch {
                silent.insert(bot.id)   // too busy to answer: its chat stays as it is
                Log.session.notice("asking what \(bot.id, privacy: .public) waits for: \(error)")
            }
        }
        if !open { asks = [:] }
        // A turn that began since the bots were read may ask already, and only the database says whose it is.
        let since = OpenBot.version(of: api.root)
        if since != version, asks.values.contains(where: { !$0.isEmpty }) {
            version = since
            read = try await sessions.offloads.run { OpenBot.found(in: api.root, jobs: jobs) }
        }
        guard let found = read else {
            // OpenBot was writing it, or it isn't the database Kelp knows. What was known stays till a later look.
            return state.withLock { ($0.saw, $0.next) = (nil, Date().addingTimeInterval(5)) }
        }
        let looks = found.looks
        let listed = Set(asks.values.joined().map(\.id)), bots = looks.map(\.bot)
        let was = state.withLock { [open, version] state -> (found: OpenBot.Found?, open: Bool) in
            defer {
                // A send that ended meanwhile may have made one of these turns a job's, and then it is all read anew.
                (state.found, state.version, state.open) = (found, state.sends == sends ? version : nil, open)
                let works = looks.contains { $0.works || $0.jobs.contains(where: \.works) }
                state.busy = open && (works || !listed.isEmpty)
                state.answered.formIntersection(listed)
                state.refused.formIntersection(listed)
            }
            return (state.found, state.open)
        }
        let same = was.found.map { ($0.looks.map(\.bot), $0.others, $0.busy) == (bots, found.others, found.busy) }
        if same != true || was.open != open {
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
                        // What holds up a job's turn is asked in that job's chat.
                        let all = (asks[id] ?? []).filter { !answered.contains($0.id) }
                        let job = look.jobs.first(where: \.holds)?.job
                        try settle(look, asks: all.first { job == nil || !$0.holds }, open: open, sessions)
                        for one in look.jobs {
                            try settle(one, asks: all.first { one.job == job && $0.holds }, open: open, sessions)
                        }
                    }
                }
            }
            if was.found?.looks.allSatisfy({ look in bots.contains { $0.id == look.bot.id } }) != true {
                try leave(bots.map(\.agent), sessions)
            }
        }
    }

    /// Brings a chat to what its bot does now: the bot's own, or a job's. A chat that is where it should be isn't
    /// touched, and one there is no need for isn't started. Runs under the bot's lock (`wakeLocks`, by its agent), as
    /// whatever else changes it.
    private func settle(_ look: OpenBot.Look, asks: BotAsk?, open: Bool, _ sessions: Sessions) throws {
        let bot = look.bot, works = open && look.works, now = look.last?.id ?? "", name = look.job ?? bot.id
        let told = kept(sessions).told[name]
        let record =
            try look.job.map { try sessions.existing($0)?.snapshot ?? sessions.store.session($0) }
            ?? session(of: bot.agent, sessions)
        if let job = look.job, record?.status ?? .exited == .exited {   // its bot goes on in OpenBot
            return keep(sessions) { kept in
                kept.told[job] = nil
                kept.jobs.indices.filter { kept.jobs[$0].session == job }.forEach { kept.jobs[$0].over = true }
            }
        }
        // What a bot did before it was first seen is no news.
        let news = told != nil && told != now
        defer {
            if told == nil || news && asks == nil && !works { keep(sessions) { $0.told[name] = now } }
        }
        if let record { try follow(look, record, news: news, sessions) }
        // The agent that gave a job waits to hear, whatever became of it.
        let ended = news ? look.last : nil
        let left = look.job != nil && ended?.answer == nil ? "\(bot.name) stopped without an answer" : nil
        let failure = ended.flatMap { $0.failure ?? left }, says = failure != nil || ended?.answer != nil && !look.seen
        let status = record?.status ?? .idle
        guard asks != nil || works || says || status == .working || status == .waiting else { return }
        let chat = try record.map { try sessions.liveSession($0.id) } ?? start(bot, in: look.folder, sessions)
        let id = chat.snapshot.id, shown = state.withLock { $0.shown[id] }
        if let asks, asks.id == shown?.id, status == .waiting { return chat.state.withLock { $0.heard() } }
        if status == .waiting { try over(id, sessions) }
        if let asks { return try show(asks, of: bot, in: id, sessions) }
        let working = chat.snapshot.status == .working
        if works {
            if working { chat.state.withLock { $0.heard() } } else { try hook(.working, id, sessions) }
        } else if says {
            if !working { try hook(.working, id, sessions) }
            try hook(.done, id, sessions, failed: failure, reply: ended?.answer)
        } else if working, open, look.job == nil {
            chat.overrideStatus(.idle)   // stopped, read there already, or what it was sent was taken back
        } else if working, !open {
            try hook(.done, id, sessions, failed: "OpenBot was closed before \(bot.name) finished")
        }
    }

    /// Gives the bot's own chat the name it has in OpenBot. Read there is read here.
    private func follow(_ look: OpenBot.Look, _ record: Session, news: Bool, _ sessions: Sessions) throws {
        guard look.job == nil else { return }
        if !record.titleManual, record.title != look.bot.name {
            try sessions.edit(record.id) { $0.title = look.bot.name }
        }
        if look.seen, record.unread, !news, [.done, .paused].contains(record.status) {
            try sessions.setUnread(record.id, false)
        }
    }

    static let keptKey = "bots"
    func kept(_ sessions: Sessions) -> Kept {
        state.withLock { state in
            if let kept = state.kept { return kept }
            let kept =
                sessions.store.look("what is kept of the bots") {
                    try $0.daemonState(Self.keptKey, as: Kept.self)
                } ?? Kept()
            state.kept = kept
            sessions.agentUsage.conversations.botJobs.withLock { $0 = kept.jobs }
            return kept
        }
    }
    func keep(_ sessions: Sessions, _ change: @Sendable (inout Kept) -> Void) {
        let was = kept(sessions)
        let all = state.withLock { state in
            var all = state.kept ?? was
            change(&all)
            all.jobs = all.jobs.suffix(Kept.most)
            state.kept = all
            return all
        }
        sessions.agentUsage.conversations.botJobs.withLock { $0 = all.jobs }
        Log.store.attempt("keeping the bots' last turns") { try sessions.store.setDaemonState(Self.keptKey, all) }
    }

    /// Says to a bot's chat what an agent's hook would.
    func hook(
        _ event: HookEvent, _ id: String, _ sessions: Sessions, failed: String? = nil, reply: String? = nil
    ) throws {
        let failure = failed.map {
            JSONValue.object(["notification_type": "stop_failure", "message": .string($0)])
        }
        let name = event == .done ? failed == nil ? "Stop" : "StopFailure" : "UserPromptSubmit"
        var hook = SessionHook(
            id: id, event: event.rawValue, notification: failure, hookName: name,
            at: ProcessInfo.processInfo.systemUptime)
        hook.reply = reply
        _ = try hook.handle(sessions)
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

    /// Starts a chat with the bot: its own, or a job in the workspace of the agent that gave it.
    private func start(_ bot: Bot, in folder: String?, for new: SessionCreate? = nil, _ sessions: Sessions) throws
        -> LiveSession
    {
        var launch = Sessions.Launch()
        (launch.title, launch.titleIsAuto, launch.parent) = (new?.title ?? bot.name, new?.title == nil, new?.parent)
        let place = folder.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? NSHomeDirectory()
        let made = try sessions.spawn(
            cwd: place, manifest: .bot(bot.agent, name: bot.name), worktreeId: new?.worktreeId, launch)
        return try sessions.liveSession(made.id)
    }

    /// The chat with the bot of this id or name: its own, which there is one of, whoever starts it, or for an agent a
    /// job, which it hears the end of.
    func open(_ id: String, for new: SessionCreate, _ sessions: Sessions) throws -> Session {
        let looks = state.withLock { $0.found?.looks ?? [] },
            named = looks.filter { $0.bot.name.lowercased() == id.lowercased() }
        guard let look = looks.first(where: { $0.bot.id == id }) ?? (named.count == 1 ? named.first : nil) else {
            throw RPCError.invalidParams("OpenBot has no bot \(id) that programs on this Mac may talk to.")
        }
        let asker = Sessions.asker ?? new.parent
        guard asker != nil else {
            let chat = try sessions.wakeLocks.withLock(look.bot.agent) {
                try session(of: look.bot.agent, sessions).map { try sessions.liveSession($0.id) }
                    ?? start(look.bot, in: look.folder, sessions)
            }
            if let prompt = new.prompt { try chat.submit(prompt, enter: new.draft != true) }
            return chat.snapshot
        }
        var job = new
        job.parent = try sessions.parent(asker, of: new)
        guard job.parent != nil, let prompt = new.prompt, new.draft != true else {
            throw RPCError.invalidParams("A bot's own chat is the user's. An agent gives a bot a job, with a prompt.")
        }
        let chat = try start(look.bot, in: look.folder, for: job, sessions), made = chat.snapshot.id
        keep(sessions) { kept in
            kept.jobs.append(.init(session: made, bot: look.bot.id))
            kept.told[made] = ""
        }
        try chat.submit(prompt, enter: true)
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
    static func bot(_ agent: String, name: String?) -> AgentManifest {
        AgentManifest(id: agent, name: name ?? "OpenBot", command: "/bin/cat", hooks: .herdr)
    }
}
