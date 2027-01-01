import Agents
import Foundation
import Testing

@testable import Core
@testable import Daemon
@testable import DaemonTestKit

// What Agents Overview comes back to by itself: planned in a turn of the user's, told to its one chat when it is due.

private let fake = AgentManifest(
    id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"], resumeArgs: ["--resume"])

private struct Plans {
    let w: World, chat: Session?
    var sessions: Sessions { w.d.sessions }

    /// With `talked`, the user has written to Overview, and its chat rests after its answer.
    init(talked: Bool = true) async throws {
        w = try await world(agents: [fake])
        _ = try w.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
        _ = try w.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
        chat = talked ? try await w.c.call(OverviewSend(text: "hello")) : nil
        if let chat {
            let live = try #require(w.d.sessions.existing(chat.id))
            #expect(try await waitFor(30) { live.state.withLock { $0.startedUp && $0.pendingPrompts.isEmpty } })
            try await turn(chat.id, saying: "Hi")
        }
    }
    /// As `kelp routine add` in Overview's chat sends it.
    func asked(
        _ name: String = "What waits for me", repo: String = "", every: Routine.Every = .weekdays, once: Date? = nil
    ) -> Routine {
        Routine(name: name, repoId: repo, agent: "other", prompt: "Say what waits for me.", every: every, once: once)
    }
    func add(_ routine: Routine) -> Task<Routine, any Error> {
        Task {
            try await Sessions.$asker.withValue(chat?.id) {
                try await RoutineSet(routine: routine).handle(w.d.workspaces.routines, conn: -1)
            }
        }
    }
    /// One that is due since a minute ago.
    func due(_ routine: Routine) throws -> Routine {
        var routine = try w.d.workspaces.routines.overviews(routine)
        (routine.id, routine.checked) = (UUID().uuidString, Date().addingTimeInterval(-120))
        try w.d.store.save(routine)
        return routine
    }
    func kept(_ id: String) throws -> Routine? { try w.d.store.db.read { try Routine.fetchOne($0, key: id) } }
    func turn(_ id: String, saying reply: String) async throws {
        _ = try await w.c.call(SessionHook(id: id, event: "working"))
        var stop = SessionHook(id: id, event: "done")
        (stop.hookName, stop.reply) = ("Stop", reply)
        _ = try await w.c.call(stop)
    }
    func runs(of id: String) async throws -> [Routine.Run] {
        try await w.c.call(RoutineList()).runs.filter { $0.routineId == id }
    }
    func tick() { w.d.workspaces.routines.tick(workspaces: w.d.workspaces) }
    func reads(_ id: String, _ words: String) async throws -> Bool {
        try await waitFor(15) { try await w.c.call(SessionRead(id: id)).contains(words) }
    }
}

private var aMinuteAgo: Date { Date().addingTimeInterval(-60) }
private var tomorrow: Date { Date().addingTimeInterval(86400) }

/// What repeats is the user's to allow, with what it is about in the question; a single time isn't asked about.
@Test func overviewPlansWhatTheUserAsksFor() async throws {
    let plans = try await Plans(), w = plans.w
    defer { w.d.stop() }
    let chat = try #require(plans.chat)
    for (repo, place) in [("", "all projects"), (w.repo.id, w.repo.name)] {
        let adding = plans.add(plans.asked(repo: repo))
        let question =
            "Allow a routine, What waits for me: “Say what waits for me.” (Fake, weekdays at 9:00, in \(place))?"
        try #require(try await waitFor(10) { try w.d.store.session(chat.id)?.summary == question })
        #expect(try await w.c.call(SessionChoose(id: chat.id, answer: "allow", question: question)))
        let added = try await adding.value
        #expect(added.chore == .overview && added.agent == "fake" && added.repoId == w.repo.id)
        #expect((added.allProjects == true) == repo.isEmpty)
        try await plans.turn(chat.id, saying: "Planned")
    }
    let once = try await plans.add(plans.asked(once: tomorrow)).value
    #expect(once.once != nil && once.enabled)

    var command = plans.asked()
    command.onlyIf = "ls"
    for refused in [command, plans.asked(once: aMinuteAgo)] {
        await #expect(throws: RPCError.self) { try await plans.add(refused).value }
    }
    // A project's routine has no single time.
    await #expect(throws: RPCError.self) {
        try await w.c.call(RoutineSet(routine: plans.asked(repo: w.repo.id, once: tomorrow)))
    }
    for _ in 1..<Routines.mostOnce { _ = try await plans.add(plans.asked(once: tomorrow)).value }
    await #expect(throws: RPCError.self) { try await plans.add(plans.asked(once: tomorrow)).value }
}

/// Claude Code has schedules of its own, one of them in the cloud: Overview's chat starts without them, so whatever it
/// plans is asked about and shown under Later.
@Test(arguments: ["CronCreate", "RemoteTrigger", "ScheduleWakeup"])
func overviewHasNoScheduleButKelps(tool: String) throws {
    let claude = AgentManifest(id: Session.claudeAgent, name: "Claude Code", command: "claude")
    let flag = "--disallowedTools=", kelp = OverviewChat(root: URL(fileURLWithPath: "/home/.kelp"))
    let denied = try #require(kelp.flags(claude).first { $0.hasPrefix(flag) }).dropFirst(flag.count)
    #expect(denied.split(separator: ",").contains(Substring(tool)))
}

/// Only the user's own message plans: in a turn a report began, and in the turn of something planned, nothing is.
@Test func aPlannedTurnOnlyReadsAndTells() async throws {
    let plans = try await Plans(), w = plans.w
    defer { w.d.stop() }
    let chat = try #require(plans.chat), live = try #require(w.d.sessions.existing(chat.id))
    func may(_ method: any Answered) -> Bool { (try? w.d.allow(method, conn: -1, caller: .session(chat.id))) != nil }
    live.state.withLock { $0.kept.turnRights.userSent() }
    #expect(may(RoutineSet(routine: plans.asked())))
    live.state.withLock { $0.kept.turnRights.ended() }
    _ = try plans.due(plans.asked(once: aMinuteAgo))
    plans.tick()
    #expect(try await plans.reads(chat.id, "status=\"due\""))
    _ = try await w.c.call(SessionHook(id: chat.id, event: "working"))
    #expect(!may(RoutineSet(routine: plans.asked())) && !may(SessionSend(id: chat.id, text: "x")))
    #expect(may(SessionList()) && may(RoutineList()))
}

/// Its run follows the chat's next turn, not the one before; the words are the chat's news, or nobody's when quiet. A
/// single time is over once it has come, and the chat stays.
@Test(arguments: [
    ("Emails wait for your merge.\nMore", Routine.Run.Outcome.done, "Emails wait for your merge.", true),
    ("[quiet] nothing waits", .quiet, "nothing waits", false), ("[failed] no network", .failed, "no network", true)
])
func overviewTellsWhatWasPlanned(
    _ reply: String, _ outcome: Routine.Run.Outcome, _ says: String, _ news: Bool
) async throws {
    let plans = try await Plans(), w = plans.w
    defer { w.d.stop() }
    let chat = try #require(plans.chat)
    try plans.sessions.setUnread(chat.id, false)
    // Its transcript still ends with what it said the day before: this turn's words come to it later.
    let before = w.root.appendingPathComponent("before.jsonl")
    try #"{"type":"assistant","message":{"content":[{"type":"text","text":"[quiet] yesterday"}]}}"#.write(
        to: before, atomically: true, encoding: .utf8)
    plans.sessions.existing(chat.id)?.transcriptPath = before.path
    let routine = try plans.due(plans.asked(once: aMinuteAgo))
    plans.tick()
    #expect(try plans.kept(routine.id)?.enabled == false)
    #expect(try await plans.reads(chat.id, "nobody is watching"))
    plans.tick()
    let open = try #require(try await plans.runs(of: routine.id).first)
    #expect(open.outcome == .running && open.sessionId == chat.id)
    try await plans.turn(chat.id, saying: reply)
    let now = try #require(plans.sessions.existing(chat.id)?.snapshot)
    #expect(now.unread == news && w.d.store.plannedName(now) == "What waits for me")
    if outcome == .done {
        #expect(now.summary == says)
        let pushed = PhonePush.message(
            now, name: "Fake", place: "Overview", details: true, planned: w.d.store.plannedName(now))
        #expect(pushed == ("What waits for me", says))
    }
    #expect(
        try await waitFor {
            plans.tick()
            return try await plans.runs(of: routine.id).first?.outcome == outcome
        })
    let over = try #require(try await plans.runs(of: routine.id).first)
    #expect(over.summary == says)
    #expect(try w.d.store.overviewSession()?.id == chat.id)
    // An answer to the user afterwards isn't what was planned.
    try w.d.store.update(Routine.Run.self, over.id) { $0.ended = $0.ended?.addingTimeInterval(-60) }
    try await plans.turn(chat.id, saying: "Merged")
    #expect(w.d.store.plannedName(try #require(plans.sessions.existing(chat.id)?.snapshot)) == nil)
}

/// It waits while the chat is in a turn and while it can't be talked to; then a single time still comes, and what
/// repeats goes on from its next time.
@Test func whatIsDueWaitsForOverview() async throws {
    let plans = try await Plans(), w = plans.w
    defer { w.d.stop() }
    let chat = try #require(plans.chat)
    _ = try await w.c.call(SessionHook(id: chat.id, event: "working"))
    let once = try plans.due(plans.asked(once: aMinuteAgo))
    plans.tick()
    #expect(try await plans.runs(of: once.id).isEmpty)
    await #expect(throws: RPCError.self) { try await w.c.call(RoutineRun(id: once.id)) }
    try await plans.turn(chat.id, saying: "Done")

    _ = try w.d.settings.set(SettingKeys.overviewTalk.key, .string("off"))
    var hourly = plans.asked(every: .hourly)
    let minute = Calendar.current.component(.minute, from: aMinuteAgo)
    hourly.time = minute
    let repeats = try plans.due(hourly)
    plans.tick()
    #expect(try await plans.runs(of: once.id).isEmpty)
    #expect(try await plans.runs(of: repeats.id).isEmpty)
    #expect(try plans.kept(once.id)?.enabled == true)

    _ = try w.d.settings.set(SettingKeys.overviewTalk.key, .string("phone"))
    plans.tick()
    #expect(try await plans.runs(of: once.id).count == 1)
    #expect(try await plans.runs(of: repeats.id).isEmpty)
}

/// With no chat of Overview's there, what is due starts one, which hears it as a report too.
@Test func whatIsDueStartsOverviewsChat() async throws {
    let plans = try await Plans(talked: false), w = plans.w
    defer { w.d.stop() }
    _ = try plans.due(plans.asked(repo: w.repo.id, once: aMinuteAgo))
    plans.tick()
    let chat = try #require(try w.d.store.overviewSession())
    #expect(try await plans.reads(chat.id, "Project: \(w.repo.name)"))
    #expect(plans.sessions.existing(chat.id)?.turnRights.users == false)
}

/// What is about every project outlives the one it is kept in; what is about one project goes with it.
@Test func aRemovedProjectTakesOnlyItsOwn() async throws {
    let plans = try await Plans(talked: false), w = plans.w
    defer { w.d.stop() }
    let other = try await w.c.call(RepoAdd(path: try makeRepo()))
    var all = try plans.due(plans.asked(once: tomorrow))
    all.repoId = w.repo.id   // it may be kept in either
    try w.d.store.save(all)
    let own = try plans.due(plans.asked(repo: w.repo.id, once: tomorrow))
    _ = try await w.c.call(RepoRemove(id: w.repo.id))
    #expect(try plans.kept(all.id)?.repoId == other.id && plans.kept(own.id) == nil)
}
