import AgentData
import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// The user's OpenBot bots: their chats are sessions that kelpd drives by what the bots do in OpenBot.

/// A daemon beside a made-up OpenBot with one bot, Ada, whose chat has been looked at once.
struct BotRig {
    let d: Daemon, c: RPCClient, root: URL, openbot: StandInOpenBot, door: StandInDoor

    init(open: Bool = true, in world: World? = nil) async throws {
        openbot = try StandInOpenBot()
        try openbot.allowScripts(true)
        try openbot.add("ada", "Ada", ["workspacePath": openbot.folder.path])
        door = try await StandInDoor(openbot)
        if !open { try door.close() }
        (d, c, root) = try world.map { ($0.d, $0.c, $0.root) } ?? daemon()
        d.agentUsage.conversations.openBot.withLock { [folder = openbot.folder] in $0 = folder }
        try await look()
    }
    func look() async throws { try await d.sessions.bots.look(d.sessions) }

    /// Ada's chat as it is now, looked at again until `holds` does.
    @discardableResult
    func chat(
        sourceLocation: SourceLocation = #_sourceLocation, _ holds: (Session) -> Bool = { _ in true }
    ) async throws -> Session {
        var chat: Session?
        try await waitFor(sourceLocation: sourceLocation) {
            try await look()
            chat = try d.store.sessions().first { $0.bot == "ada" && $0.parent == nil }.map {
                d.sessions.existing($0.id)?.snapshot ?? $0
            }
            return chat.map(holds) == true
        }
        return try #require(chat, sourceLocation: sourceLocation)
    }
    /// Ada answers a message with `answer` in the turn `id`.
    func answers(_ id: String, _ answer: String?, at minute: Int, _ outcome: String = "completed") throws {
        if let answer {
            let at = StandInOpenBot.at(minute)
            try openbot.message("m-\(id)", in: "ada", turn: id, "assistant", "agentMessage", answer, at: at)
        }
        try openbot.turn(id, of: "ada", from: minute, outcome)
    }
}

/// What a bot does in OpenBot shows on its chat, whose session is made when it's first needed. What it did before Kelp
/// saw it is no news.
@Test(.timeLimit(minutes: 1)) func aBotsWorkShowsOnItsChat() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    #expect(try rig.d.store.sessions().isEmpty)
    try rig.openbot.turn("t1", of: "ada", from: 1)
    let working = try await rig.chat { $0.status == .working }
    #expect(working.title == "Ada" && working.worktreeId == nil && working.cwd == rig.openbot.folder.path)
    try rig.answers("t1", "All good.", at: 1)
    #expect(try await rig.chat { $0.status == .done }.unread)
    let turns = rig.d.agentUsage.conversations.phoneConversation(of: working, live: nil).turns
    #expect(turns.map(\.text) == ["All good."])

    // Looked at in OpenBot: no news here either.
    try rig.openbot.read("m-t1", of: "ada")
    try await rig.chat { !$0.unread }
    try rig.openbot.turn("t2", of: "ada", from: 3)
    try await rig.chat { $0.status == .working }
    try rig.openbot.read("m-t2", of: "ada")
    try rig.answers("t2", "Again.", at: 3)
    #expect(try await rig.chat { $0.status == .idle }.unread == false)

    // One that failed says why, and one that was stopped says nothing.
    try rig.openbot.turn("t3", of: "ada", from: 5, "failed")
    try rig.openbot.delivery("d3", to: "ada", "failed", turn: "t3", error: "No credits left.")
    #expect(try await rig.chat { $0.status == .error }.summary == "No credits left.")
    try rig.openbot.turn("t4", of: "ada", from: 7)
    try await rig.chat { $0.status == .working }
    try rig.openbot.turn("t4", of: "ada", from: 7, "interrupted")
    try await rig.chat { $0.status == .idle }
    #expect(try rig.d.store.sessions().count == 1)
}

/// Where a bot's chat is comes from OpenBot's database, which is copied and read again only when its files changed: a
/// chat on screen asks every few seconds.
@Test(.timeLimit(minutes: 1)) func aBotsChatIsFoundWithoutReadingOpenBotAgain() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    try rig.answers("t1", "All good.", at: 1)
    let chat = try await rig.chat { $0.status == .done }, conversations = rig.d.agentUsage.conversations
    let file = try #require(conversations.chatFile(of: chat, live: nil))

    // The same files, which can't be read now.
    let db = rig.openbot.folder.appendingPathComponent("openbot.db").path
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: db)
    #expect(conversations.chatFile(of: chat, live: nil) == file)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: db)

    // They changed: Ada lets no program in any more.
    try rig.openbot.allowScripts(false)
    #expect(conversations.chatFile(of: chat, live: nil) == nil)
}

/// An answer that came while kelpd was away is news once it's back; the one it told of is not told again.
@Test(.timeLimit(minutes: 1)) func aBotsNewsIsToldOnceOverARestart() async throws {
    let rig = try await BotRig()
    try rig.answers("t1", "One.", at: 1)
    let chat = try await rig.chat { $0.status == .done }
    try rig.d.sessions.setUnread(chat.id, false)
    rig.d.stop()
    #expect(try rig.d.store.session(chat.id)?.status == .paused)

    let next = try await restarted(rig.root)
    defer { next.stop() }
    next.agentUsage.conversations.openBot.withLock { [folder = rig.openbot.folder] in $0 = folder }
    try await next.sessions.bots.look(next.sessions)
    #expect(next.sessions.existing(chat.id) == nil)   // nothing new: it sleeps on
    try rig.answers("t2", "Two.", at: 3)
    try await waitFor {
        try await next.sessions.bots.look(next.sessions)
        return next.sessions.existing(chat.id)?.snapshot.status == .done
    }
}

/// What is typed into a bot's chat goes to OpenBot, one after another, and nothing into its program.
@Test(.timeLimit(minutes: 1)) func wordsForABotGoToOpenBot() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    let chat = try await rig.c.call(SessionCreate(agent: "openbot:ada"))
    #expect(chat.bot == "ada" && chat.status == .idle)
    #expect(try await rig.c.call(SessionCreate(agent: "openbot:ada")).id == chat.id)
    // It is the user's: an agent gets none of its own by asking for it.
    await #expect(throws: RPCError.self) {
        try await rig.c.call(SessionCreate(agent: "openbot:ada", parent: chat.id))
    }
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "look at this\nplease"))
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "/clear"))
    try await waitFor { rig.door.asked.count == 2 }
    let first = try #require(rig.door.asked.first)
    #expect(first.hasPrefix("POST ada/messages {") && first.contains(#""text":"look at this\nplease""#))
    #expect(rig.door.asked.last == "POST ada/context/clear {}")
    #expect(try rig.d.sessions.printed(chat.id, bytes: 1000) == "")
    // Nothing runs there after all (a cleared chat has no turn): the row doesn't say so for ever.
    #expect(try await rig.chat { $0.status == .idle }.title == "Ada")
    // A draft would be sent, not left for the user to finish: a bot has no prompt.
    await #expect(throws: RPCError.self) {
        try await rig.c.call(SessionSend(id: chat.id, text: "draft", enter: false))
    }
    #expect(rig.door.asked.count == 2)
}

/// A message OpenBot doesn't take stays in the chat, which says why in OpenBot's words.
@Test(.timeLimit(minutes: 1)) func aRefusedMessageIsKept() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    let chat = try await rig.c.call(SessionCreate(agent: "openbot:ada"))
    rig.door.refuse(429, "30 requests in the last hour.")
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "one more"))
    let refused = try await rig.chat { $0.status == .error }
    #expect(refused.summary == "Not sent: 30 requests in the last hour.")
    #expect(refused.next == ["one more"] && refused.nextHeld == 1)
}

/// A window that helps to connect bots hears of those not let in yet, by name only, of one that works, and of the
/// switch once it's on.
@Test(.timeLimit(minutes: 1)) func aBotLetInIsTold() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    let told = OSAllocatedUnfairLock<BotsEvent?>(initialState: nil)
    rig.c.onNotification = { name, params in
        if name == BotsEvent.name { told.withLock { $0 = try? params.decode(BotsEvent.self) } }
    }
    rig.c.notify(WatchStart(.bots))
    func tells(_ holds: (BotsEvent) -> Bool) async throws {
        try await waitFor {
            try await rig.look()
            return told.withLock(\.self).map(holds) == true
        }
    }
    try rig.openbot.add("juno", "Juno", ["allowAutomation": false, "title": "Releases"], order: 1)
    try await tells { $0.others == [Bot(id: "juno", name: "Juno")] && $0.bots.count == 1 && $0.busy == false }
    try rig.openbot.turn("t1", of: "juno", from: 1)
    try await tells { $0.busy == true }
    try rig.openbot.run("UPDATE projection_agents SET agent_json = json_remove(agent_json, '$.allowAutomation')")
    try await tells { $0.others == [] && $0.bots.map(\.name) == ["Ada", "Juno"] }
}

/// OpenBot is started for a message when it's closed. Closed while a bot works, its chat says so.
@Test(.timeLimit(minutes: 1)) func aMessageStartsOpenBot() async throws {
    let rig = try await BotRig(open: false)
    defer { rig.d.stop() }
    let ada = Bot(id: "ada", name: "Ada", routines: [])
    #expect(rig.d.sessions.bots.event == BotsEvent(bots: [ada], open: false, others: [], busy: false))
    let started = OSAllocatedUnfairLock(initialState: 0)
    rig.d.sessions.bots.launch.withLock { $0 = { started.withLock { $0 += 1 } } }
    let chat = try await rig.c.call(SessionCreate(agent: "openbot:ada"))
    _ = try await rig.c.call(SessionSend(id: chat.id, text: "hi"))
    try await waitFor { started.withLock(\.self) == 1 }
    #expect(rig.d.sessions.existing(chat.id)?.snapshot.status == .working)
    let door = try await StandInDoor(rig.openbot)
    try await waitFor { door.asked.count == 1 }
    #expect(started.withLock(\.self) == 1)

    try rig.openbot.turn("t1", of: "ada", from: 1)
    try await rig.chat { $0.status == .working }
    #expect(rig.d.sessions.bots.event?.open == true)
    try door.close(crash: true)
    #expect(try await rig.chat { $0.status == .error }.summary == "OpenBot was closed before Ada finished")
    #expect(rig.d.sessions.bots.event?.open == false)
}

/// A bot whose switch the user turns off is read no more, and its chat goes from Kelp. A database that can't be read
/// for a moment takes nothing away.
@Test(.timeLimit(minutes: 1)) func aBotTurnedOffLeaves() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    // The test takes the ticker's turn to look: a look begun before a change could end after the test's own and undo it.
    let isOurs = try await waitFor {
        rig.d.sessions.bots.state.withLock { state in
            defer { state.looking = true }
            return !state.looking
        }
    }
    #expect(isOurs)
    _ = try await rig.c.call(SessionCreate(agent: "openbot:ada"))
    try rig.openbot.run("ALTER TABLE projection_deliveries RENAME TO away")
    try await rig.look()
    #expect(try rig.d.store.sessions().count == 1 && rig.d.sessions.bots.event?.bots.count == 1)
    try rig.openbot.run("ALTER TABLE away RENAME TO projection_deliveries")
    try rig.openbot.allowScripts(false)
    try await rig.look()
    #expect(try rig.d.store.sessions().isEmpty && rig.d.sessions.bots.event?.bots.isEmpty == true)
    await #expect(throws: RPCError.self) { try await rig.c.call(SessionCreate(agent: "openbot:ada")) }
}

@Test(.timeLimit(minutes: 1)) func aRoutineRunsWhenAsked() async throws {
    let rig = try await BotRig()
    defer { rig.d.stop() }
    _ = try await rig.c.call(BotsRunRoutine(bot: "ada", routine: "r1"))
    #expect(rig.door.asked == ["POST ada/routines/r1/run {}"])
    rig.door.refuse(404, "Routine not found")
    do {
        _ = try await rig.c.call(BotsRunRoutine(bot: "ada", routine: "gone"))
        Issue.record("a routine that is gone ran")
    } catch { #expect("\(error)".contains("Routine not found")) }
}
