import AgentData
import Agents
import Core
import Foundation

// What the user says to a bot: messages, and answers to what it asks.
extension Bots {
    /// Shows what a bot asks as its chat's question, and takes the answer given in Kelp to OpenBot. Answered in
    /// OpenBot, it goes with the next look.
    func show(_ ask: BotAsk, of bot: Bot, in id: String, _ sessions: Sessions) throws {
        let refused = state.withLock { $0.refused.contains(ask.id) }
        let ask = refused ? .elsewhere(ask.id, bot.name) : ask, at = ProcessInfo.processInfo.systemUptime
        state.withLock { $0.shown[id] = ask }
        _ = try SessionHook(
            id: id, event: HookEvent.waiting.rawValue, notification: ask.notification, hookName: "PermissionRequest",
            at: at
        ).handle(sessions)
        guard ask.kind != .elsewhere else { return }
        sessions.permissions.listen(id, at: at, within: 86400) { [self] answer in
            Task {
                state.withLock { state in
                    if state.shown[id]?.id == ask.id { state.shown[id] = nil }
                    if answer != nil { state.begins(bot.id) }
                }
                guard let answer else { return }   // over, or a day went by: a look that still finds it shows it again
                await give(answer, to: ask, of: bot.id, api(sessions.agentUsage))
                state.withLock { $0.ends(bot.id) }
            }
        }
    }

    /// Answers `ask`. One OpenBot didn't take shows again with the next look.
    private func give(_ answer: String, to ask: BotAsk, of bot: String, _ api: OpenBotAPI) async {
        state.withLock { _ = $0.answered.insert(ask.id) }
        do {
            if ask.kind == .permission {
                try await api.allow(answer != "deny", ask.id, of: bot)
            } else {
                try await api.answer(ask.answers(answer) ?? [:], to: ask.id, of: bot)
            }
        } catch {
            Log.session.notice("answering \(bot, privacy: .public) in OpenBot: \(error)")
            state.withLock { state in
                state.answered.remove(ask.id)
                if (error as? OpenBotAPI.Refusal)?.status == 403 { state.refused.insert(ask.id) }   // its owner's only
            }
        }
    }

    /// Sends the bot what was typed into its chat `id`, after what was typed before it. Words said while it asks are
    /// the answer to its question, or a no to its permission and what to do instead. What only OpenBot takes an answer
    /// to goes on being asked, and the words wait behind it there.
    func say(_ text: String, in id: String, to bot: String, _ sessions: Sessions) {
        let asked = sessions.wakeLocks.withLock(Bot(id: bot, name: "").agent) {
            let waits = sessions.existing(id)?.snapshot.status == .waiting
            let asked = state.withLock { state in
                state.begins(bot)
                return waits ? state.shown[id] : nil
            }
            Log.session.attempt("starting a turn of \(bot)") {
                if asked == nil {
                    try hook(.working, id, sessions)
                } else if asked?.kind != .elsewhere {
                    try over(id, sessions)
                }
            }
            return asked
        }
        state.withLock { state in
            state.line[id] = Task { [self, before = state.line[id]] in
                await before?.value
                await deliver(text, asked, in: id, to: bot, sessions)
                self.state.withLock { $0.ends(bot) }
            }
        }
    }

    private func deliver(_ text: String, _ asked: BotAsk?, in id: String, to bot: String, _ sessions: Sessions) async {
        let api = api(sessions.agentUsage), message = UUID().uuidString
        do {
            if let asked, case .question(let parts) = asked.kind, let first = parts.first {
                state.withLock { _ = $0.answered.insert(asked.id) }
                return try await api.answer([first.id: [text]], to: asked.id, of: bot)
            }
            if let asked, asked.kind == .permission { await give("deny", to: asked, of: bot, api) }
            try await reached {
                let job = kept(sessions).jobs.contains { $0.session == id }
                if text == "/clear" {
                    // It would take the user's own talk with the bot too.
                    if job { throw OpenBotAPI.Refusal(status: 0, description: "only its own chat starts a new one") }
                    return try await api.clear(bot)
                }
                let sent = try await api.send(text, id: message, to: bot)
                guard job else { return }
                keep(sessions) { kept in
                    if let at = kept.jobs.firstIndex(where: { $0.session == id }) { kept.jobs[at].sent += sent }
                }
            }
        } catch {
            // The words stay in the chat, among the messages held for later, to send again or take back.
            let why = (error as? OpenBotAPI.Refusal)?.description ?? "OpenBot didn't answer"
            Log.session.attempt("keeping what \(id) couldn't send") {
                try sessions.edit(id) { session in
                    session.next = [text] + (session.next ?? [])
                    session.nextHeld = session.next?.count
                }
                try hook(.done, id, sessions, failed: "Not sent: \(why)")
            }
        }
    }

    /// Runs `call`, and again while OpenBot starts, which it is made to when it is closed.
    fileprivate func reached(_ call: () async throws -> Void) async throws {
        let end = Date().addingTimeInterval(90)
        var started = false
        while true {
            do { return try await call() } catch let error where Self.passes(error) && Date() < end {
                if !started { try await Slots.elsewhere(launch.withLock { $0 }) }
                started = true
                try await Task.sleep(for: .milliseconds(500))
            }
        }
    }
    private static func passes(_ error: Error) -> Bool {
        error is OpenBotAPI.Closed || (error as? URLError)?.code == .timedOut
    }

    static func launchOpenBot() {
        guard ProcessInfo.processInfo.environment["KELP_OPENBOT"] == nil else { return }   // a made-up one has no app
        Log.session.attempt("starting OpenBot") {
            _ = try Subprocess.output(["/usr/bin/open", "-gj", "-b", "app.openbot.desktop"], cwd: "/", timeLimit: 30)
        }
    }
}

extension Bots.State {
    /// Something is on its way to `bot`, and till it is there a look leaves its chat alone.
    mutating func begins(_ bot: String) { sending[bot, default: 0] += 1 }
    /// It is there, or never will be. A look that began before that is out of date, and the next one reads it all anew.
    mutating func ends(_ bot: String) {
        sending[bot, default: 1] -= 1
        sends[bot, default: 0] += 1
        (saw, version) = (nil, nil)
    }
}

/// What a call to OpenBot itself takes.
struct BotDoor {
    let bots: Bots, api: OpenBotAPI
    init(_ bots: Bots, _ usage: AgentUsage) { (self.bots, api) = (bots, bots.api(usage)) }
}

extension BotsRunRoutine: AsyncHandled {
    var fence: Fence { Fence(notForAgents: "The OpenBot bots are the user's.") }
    func handle(_ door: BotDoor) async throws -> Done {
        do {
            try await door.bots.reached { try await door.api.run(routine, of: bot) }
        } catch let refusal as OpenBotAPI.Refusal {
            throw RPCError.invalidParams(refusal.description)
        } catch is OpenBotAPI.Closed { throw RPCError.internalError("OpenBot didn't answer") }
        return Done()
    }
}
