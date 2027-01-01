import AgentData
import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What an agent gives a bot to do: a child session of that agent, which shows only that job of the bot's one chat.

/// An agent in a project, beside a made-up OpenBot with the bot Ada.
private struct JobRig {
    let rig: BotRig, agent: Session
    init() async throws {
        // It keeps what it's told off its screen, where a report's question would read as its own.
        let fake = AgentManifest(
            id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "stty -echo -icanon; exec cat > heard"],
            resumeArgs: ["--again"])
        let world = try await world(agents: [fake])
        agent = try await world.c.call(
            SessionCreate(worktreeId: try await firstWorkspace(world).id, agent: "fake"))
        rig = try await BotRig(in: world)
    }
    func give(_ words: String, to bot: String = "openbot:Ada") async throws -> Session {
        try await rig.c.call(
            SessionCreate(worktreeId: agent.worktreeId, agent: bot, prompt: words, parent: agent.id))
    }
    /// The job as it is now, looked at again until `holds` does.
    @discardableResult
    func job(_ id: String, sourceLocation: SourceLocation = #_sourceLocation, _ holds: (Session) -> Bool)
        async throws -> Session
    {
        var job: Session?
        try await waitFor(sourceLocation: sourceLocation) {
            try await rig.look()
            job = rig.d.sessions.existing(id)?.snapshot
            return job.map(holds) == true
        }
        return try #require(job, sourceLocation: sourceLocation)
    }
    /// What was typed into the agent.
    var heard: String {
        FileManager.default.contents(atPath: agent.cwd + "/heard").map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// The agent is told `words`. A report waits till its terminal has been quiet for a while.
    func hears(_ words: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await waitFor(30, sourceLocation: sourceLocation) { heard.contains(words) }
    }
}

/// The agent hears the bot's answer, and the bot's own chat, which nobody opened, isn't even made for it.
@Test(.timeLimit(minutes: 1)) func aBotsAnswerReachesTheAgentThatAsked() async throws {
    let jobs = try await JobRig(), rig = jobs.rig
    defer { rig.d.stop() }
    let job = try await jobs.give("Check the retry limits")
    #expect(job.bot == "ada" && job.parent == jobs.agent.id && job.title == "Ada")
    #expect(job.worktreeId == jobs.agent.worktreeId)
    try await waitFor { rig.door.asked.count == 1 }
    try rig.openbot.turn("t0", of: "ada", from: 0, "completed")   // of another day
    try rig.openbot.delivery("d1", to: "ada", "running", turn: "t1")
    try rig.openbot.turn("t1", of: "ada", from: 1)
    try rig.openbot.message(
        "u1", in: "ada", turn: "t1", "user", nil, "Check the retry limits", at: StandInOpenBot.at(1))
    try await jobs.job(job.id) { $0.status == .working }
    try rig.answers("t1", "They disagree.", at: 1)
    try rig.openbot.delivery("d1", to: "ada", "completed", turn: "t1")
    let done = try await jobs.job(job.id) { $0.status == .done }
    try await jobs.hears("They disagree.")
    #expect(jobs.heard.contains("status=\"done\""))
    let turns = rig.d.agentUsage.conversations.phoneConversation(of: done, live: nil).turns
    #expect(turns.map(\.text) == ["Check the retry limits", "They disagree."])
    #expect(try rig.d.store.sessions().filter { $0.bot != nil }.count == 1)

    // The agent goes on with it in the same job.
    _ = try await rig.c.call(SessionSend(id: job.id, text: "Which one is right?"))
    try await waitFor { rig.door.asked.count == 2 }
    try rig.openbot.delivery("d2", to: "ada", "running", turn: "t2")
    try rig.answers("t2", "The server's.", at: 3)
    try rig.openbot.delivery("d2", to: "ada", "completed", turn: "t2")
    try await jobs.job(job.id) { $0.status == .done }
    try await jobs.hears("The server's.")

    // Its chat closed, the job is over here, and still no news of the bot's own chat.
    _ = try await rig.c.call(SessionKill(id: job.id))
    try await waitFor { try rig.d.store.session(job.id)?.status == .exited }
    try await rig.look()
    try await rig.look()
    #expect(rig.d.sessions.bots.kept(rig.d.sessions).jobs.map(\.over) == [true])
    #expect(try rig.d.store.sessions().filter { $0.bot != nil }.count == 1)
}

/// What a bot needs for a job is asked in that job's chat, and the agent hears of whatever ends it.
@Test(.timeLimit(minutes: 1)) func aJobAsksInItsOwnChatAndAlwaysEnds() async throws {
    let jobs = try await JobRig(), rig = jobs.rig
    defer { rig.d.stop() }
    let job = try await jobs.give("Publish it", to: "openbot:ada")
    try await waitFor { rig.door.asked.count == 1 }
    try rig.openbot.delivery("d1", to: "ada", "running", turn: "t1")
    try rig.openbot.turn("t1", of: "ada", from: 1)
    rig.door.waits("ada", #"{"requestId":"ask","kind":"command","command":"npm publish"}"#, "approvals")
    #expect(try await jobs.job(job.id) { $0.status == .waiting }.summary == "Allow npm publish?")
    #expect(try rig.d.store.sessions().filter { $0.bot != nil }.count == 1)
    #expect(try await rig.c.call(SessionChoose(id: job.id, answer: "deny", question: "Allow npm publish?")))
    try await waitFor { rig.door.asked.last?.contains("decline") == true }
    // It would take the user's own talk with the bot too.
    _ = try await rig.c.call(SessionSend(id: job.id, text: "/clear"))
    try await jobs.hears("only its own chat")
    #expect(!rig.door.asked.contains { $0.contains("clear") })

    try rig.openbot.turn("t1", of: "ada", from: 1, "interrupted")
    try rig.openbot.delivery("d1", to: "ada", "interrupted", turn: "t1")
    try await jobs.hears("Ada stopped without an answer")
}

/// A look that read the bots before a message was known to be a job's doesn't stand: the turn is the job's after all.
@Test(.timeLimit(minutes: 1)) func aMessageSentDuringALookIsTheJobs() async throws {
    let jobs = try await JobRig(), rig = jobs.rig, bots = rig.d.sessions.bots
    defer { rig.d.stop() }
    let job = try await jobs.give("Check it")
    try await waitFor { bots.kept(rig.d.sessions).jobs.first?.sent == ["d1"] }
    bots.state.withLock { $0.begins("ada") }
    try rig.openbot.delivery("d2", to: "ada", "running", turn: "t1")
    try rig.openbot.turn("t1", of: "ada", from: 1)
    rig.door.meanwhile { [sessions = rig.d.sessions] in
        bots.keep(sessions) { $0.jobs[0].sent.append("d2") }
        bots.state.withLock { $0.ends("ada") }
    }
    try await rig.look()
    try await rig.look()
    #expect(try rig.d.store.sessions().filter { $0.bot != nil }.map(\.id) == [job.id])   // no news of its own chat
}

/// A job that begins and asks while a look is under way asks in its own chat too.
@Test(.timeLimit(minutes: 1)) func whatAJobAsksDuringALookIsTheJobs() async throws {
    let jobs = try await JobRig(), rig = jobs.rig
    defer { rig.d.stop() }
    let job = try await jobs.give("Publish it")
    try await waitFor { rig.d.sessions.bots.kept(rig.d.sessions).jobs.first?.sent == ["d1"] }
    rig.door.meanwhile { [openbot = rig.openbot, door = rig.door] in
        try? openbot.delivery("d1", to: "ada", "running", turn: "t1")
        try? openbot.turn("t1", of: "ada", from: 1)
        door.waits("ada", #"{"requestId":"ask","kind":"command","command":"npm publish"}"#, "approvals")
    }
    #expect(try await jobs.job(job.id) { $0.status == .waiting }.summary == "Allow npm publish?")
    #expect(try rig.d.store.sessions().filter { $0.bot != nil }.map(\.id) == [job.id])
}

/// A job outlives kelpd: the next one knows which messages are its.
@Test(.timeLimit(minutes: 1)) func aJobGoesOnOverARestart() async throws {
    let jobs = try await JobRig(), rig = jobs.rig
    let job = try await jobs.give("Check it")
    try await waitFor { rig.d.sessions.bots.kept(rig.d.sessions).jobs.first?.sent == ["d1"] }
    rig.d.stop()
    let next = try await restarted(rig.root)
    defer { next.stop() }
    next.agentUsage.conversations.openBot.withLock { [folder = rig.openbot.folder] in $0 = folder }
    try rig.answers("t1", "Checked.", at: 1)
    try rig.openbot.delivery("d1", to: "ada", "completed", turn: "t1")
    try await waitFor {
        try await next.sessions.bots.look(next.sessions)
        return next.sessions.existing(job.id)?.snapshot.status == .done
    }
}
