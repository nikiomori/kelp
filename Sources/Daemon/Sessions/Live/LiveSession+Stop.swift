import Agents
import Core
import Foundation

// Stopping an agent with its own keys, and what some do with a message they were stopped over before its first word
// (`AgentManifest.GivesBack`): it stands in their own field again, where the next message would be glued to it. Crush
// drops those that wait in its queue.

extension SessionStop: AsyncHandled {
    static let agents = AgentAccess.none   // the user's Stop; an agent asks the user, or ends the session it started
    var fence: Fence { Fence(actsOn: id, answersQuestion: true) }
    func handle(_ permissions: PermissionWaits) async throws -> String? {
        guard let session = permissions.live[id] else { return nil }
        // Over a permission Kilo's key only opens a field for what to do instead. Its plugin turns the permission down.
        if session.snapshot.agent == "kilo",
            session.answeredThroughHook(nil, take: { permissions.answerPermission(id, "deny", to: $0?.id) }) != nil
        {
            return nil
        }
        let only = session.state.withLock { $0.onlyHelpersWork && $0.record.subagents != nil ? $0.agent.name : nil }
        if let only { throw RPCError.refused("Only \(only) can stop the agents it started: ask it to.") }
        return try await session.stop(takes: takes)
    }
}

extension LiveSession {
    /// Presses the keys that stop the turn, or the first of them for what the agent asks: it closes that. oh-my-pi's
    /// own question takes two, as the first only leaves its form. Returns what is to be looked at then (`takeBack`):
    /// nothing else is typed until it was.
    private func pressStop() -> Stopped? {
        let over = overCrushsField()   // now: once that is gone, its Esc would reach the turn
        let queue = crushsQueue(), users = usersDialog()
        let (keys, look) = state.withLock { st -> ([String], Stopped?) in
            // Before its first prompt an agent asks whether to start at all, and the key would quit it.
            guard st.waits ? st.typedYet && !st.onlyHelpersAsk : st.record.status == .working && !st.onlyHelpersWork,
                // Pressed once more as it stops, ⌃C would be on its way to quit it. Marked here, for a double click.
                Date().timeIntervalSince(st.stopKeyAt) >= 2
            else { return ([], nil) }
            st.stopKeyAt = Date()
            if let users { return (users.map { [$0.wayOut ?? "\u{1B}"] } ?? [], nil) }
            // What its turn asks is turned down, whether Crush told it or not.
            let isTurns = over?.option(for: "deny") != nil || st.dialog.menu?.isForm == true
            let isUntold = st.waits && st.isCrushsUntold && !isTurns
            guard !st.waits || isUntold else {
                let times = st.agent.id == "omp" && !st.record.asksPermission ? 2 : 1
                return (st.agent.stopKeys.prefix(1).flatMap { Array(repeating: $0, count: times) }, nil)
            }
            let wayOut = [over?.wayOut].compactMap(\.self)
            // The turn that a dialog is over goes on. The one that waits for a program is stopped.
            if isUntold, over?.isProgram != true || !st.isAtWork { return (wayOut, nil) }
            let field = st.agent.givesBack != nil && st.kept.typing.isEmpty ? Stopped.field : nil
            let asks = st.agent.id == "grok" && st.record.subagents != nil ? Stopped.agents : nil
            let look = st.tuning ? nil : queue.map(Stopped.queue) ?? field ?? asks
            if look != nil { st.tuning = true }
            // OpenCode's own keys end its turn, and leave the agents it started at work.
            let helpers = st.agent.id == "opencode" && st.record.subagents != nil ? [Hooks.stopsHelpers] : []
            return (wayOut + st.agent.stopKeys + helpers, look)
        }
        keys.forEach(press)
        return look
    }

    /// Where what the agent was stopped over may be, or that Grok asks whether the agents it started stop too: its turn
    /// goes on until it is told, and what is typed then is lost.
    /// Limit: not in tmux, where Grok tells of no agents.
    private enum Stopped { case field, queue([String]), agents }

    private func press(_ key: String) {
        if key == Hooks.stopsHelpers { write(Data(key.utf8)) } else { userInput(Data(key.utf8)) }
        sends.async { [pty] in   // what comes sooner is read as one key with it: Esc and "/" as ⌥/
            pty.waitForWrites()
            Thread.sleep(forTimeInterval: 0.15)
        }
    }

    /// Stops the turn, or closes what the agent asks. A message the agent took back for it leaves its field, and with
    /// `takes` the chat too: its words are returned.
    @discardableResult
    func stop(takes: Bool = false) async throws -> String? {
        // The key would close the model screen (`tune`).
        if state.withLock(\.tuning) { _ = try await soon(30) { !state.withLock(\.tuning) } }
        guard let look = pressStop() else { return nil }
        return try await takeBack(look, takes)
    }

    /// Stops the turn of a chat whose tab closes. The keys are on their way when this returns, before any typed next,
    /// unless Kelp has the model screen open.
    func stopClosing() {
        if state.withLock(\.tuning) {
            _ = Task { try await stop() }
        } else if let look = pressStop() {
            _ = Task { try await takeBack(look, false) }
        }
    }

    private func takeBack(_ look: Stopped, _ takes: Bool) async throws -> String? {
        defer { state.withLock { $0.tuning = false } }
        if case .agents = look {
            // It doesn't ask where its settings say what to do.
            if try await soon(20, { shown().contains(/1 \([○●]\) Stop running/) }) { write(Data("1".utf8)) }
            return nil
        }
        if case .queue(let sent) = look {
            await withCheckedContinuation { pressed in sends.async { pressed.resume() } }
            // Else Crush had just taken them up: the first Esc wasn't for its queue, and the turn is over.
            guard try await soon(10, crushAsksAgain) else { return nil }
            press("\u{1B}")
            // Limit: they are lost where nobody takes them, as when its tab closes.
            return takes && !sent.isEmpty ? sent.joined(separator: "\n") : nil
        }
        guard let sent = try await givenBack() else { return nil }
        write(Data(repeating: 0x7F, count: sent.text.utf16.count + 10))
        guard try await soon(20, { field().isEmpty }) else {
            noteUnsent(sent.text)
            return nil
        }
        return state.withLock { st in
            guard takes, st.agent.givesBack == .taken else { return nil }   // the conversation has it still
            st.kept.takenBack = DateInterval(start: sent.at, end: max(sent.at, Date()))
            return sent.text
        }
    }

    /// Whether the agent took back the message its conversation has from `at`. Its file keeps the message, last, until
    /// the next one goes on from before it.
    func tookBack(_ at: Date?) -> Bool {
        guard let at, let span = state.withLock({ $0.kept.takenBack }) else { return false }
        return span.contains(at)
    }

    /// After a stop of the user's own in the terminal: a message in the agent's field again is text not sent.
    func noteGivenBack() {
        _ = Task { if let sent = try await givenBack() { noteUnsent(sent.text) } }
    }

    private func noteUnsent(_ text: String) {
        state.withLock { st in
            guard st.kept.typing.isEmpty else { return }
            (st.kept.typing, st.kept.boxEmpty) = (text, false)
        }
    }

    /// The message sent last, once it stands in the agent's field again. Its turn is over then.
    private func givenBack() async throws -> (text: String, at: Date)? {
        let sent = state.withLock { (text: $0.lastSent, at: $0.lastSentAt) }
        guard !sent.text.isEmpty, try await soon(10, { Self.ends(sent.text, with: field()) }) else { return nil }
        endCutTurn(isBack: true)
        return sent
    }

    /// Looks `times` times, a tenth of a second apart, whether `done` is so.
    func soon(_ times: Int, _ done: () -> Bool) async throws -> Bool {
        for _ in 0..<times {
            try await Task.sleep(for: .milliseconds(100))
            if done() { return true }
        }
        return false
    }

    /// The screen's rows down to the cursor, of the last what stands before it.
    func toCursor() -> [String] {
        guard let size = pty.size else { return [] }
        return Log.session.attempt("reading an agent's field") {
            try Screen.toCursor(of: state.withLock { $0.drawn }, cols: size.cols, rows: size.rows)
        } ?? []
    }
    func beforeCursor() -> String { toCursor().last ?? "" }

    /// Its words, when it stands in the agent's field. Crush begins the second row of a text and the next with ":::",
    /// and a Hermes at work has its "☤" before the field's mark.
    func field() -> String { Self.field(beforeCursor()) }
    static func field(_ row: String) -> String {
        words(row.drop { $0.isWhitespace || "❯›>*╰─│┃:☤".contains($0) })
    }

    /// Whether `row` of the field is the last of `text`, or stands for something pasted in it. The pictures a message
    /// begins with stand as marks before its words ("[Image #1] Look"). oh-my-pi's marks are a sign with a number, by
    /// its symbols: emoji, a Nerd Font's, or letters.
    static func ends(_ text: String, with row: String) -> Bool {
        let row = MusePath.unmarked(row)
        return !row.isEmpty
            && (words(text).hasSuffix(row.replacing(/^((\[Image #?\d+\]|(📷|\u{F03E}|img) #\d+) ?)+/, with: ""))
                || row.contains(/\[(Pasted|Paste|Image)\b[^\]]*\]$|(^|\ )(📷|📄|\u{F03E}|\u{F15C}|img|txt) #\d+$/))
    }
    private static func words(_ text: some StringProtocol) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The answer that `keys` typed in the terminal give a permission whose "No" ends the turn: the one with that key,
    /// the "No" at Esc, and at Return the one the cursor is on, which only the screen tells.
    /// Limit: Crush shows its cursor by color alone, so a "No" it is moved to isn't seen, and neither is a click.
    func answer(by keys: Data) -> String? {
        let asked = state.withLock { st in st.endsAtNo ? st.dialog.menu.map { ($0, st.drawn) } : nil }
        guard let (menu, drawn) = asked, let size = pty.size else { return nil }
        if Self.isStopKey(keys) { return menu.option(for: "deny")?.label }
        if keys.contains(0x0D) { return self.menu(drawn, size, nil)?.options.first(where: \.marked)?.label }
        return menu.options.first { $0.key.map { Data($0.utf8) } == keys }?.label
    }

    /// What an agent prints once its turn was cut short: Claude Code's "Interrupted · What should Claude do instead?"
    /// (for Esc on its question, which ends the turn with no hook, "Declined to answer Claude's questions"), Codex's
    /// "■ Conversation interrupted - tell the model what to do differently." Words placed one by one come with odd spacing.
    static let stoppedMarkers = [
        "Interrupted", "What should Claude do instead", "tell Claude what to do",
        "declined to answer questions", "Declined to answer Claude", "Conversation interrupted",
        "tell the model what to do"
    ]
    static func printedStopped(_ seen: String) -> Bool {
        let flat = seen.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return stoppedMarkers.contains(where: flat.contains)
    }
}

extension LiveSession.State {
    /// Whether an idle the agent reports now is the stop the user asked for. What was sent since is another turn's, and
    /// a stop pressed before the agent took a message up is still that message's.
    /// Limit: a line typed by hand in the agent's terminal isn't known as sent, so its turn may read as stopped.
    var stopsNow: Bool { isJustAfter(stopKeyAt) || refusesNow }
    /// Whether the end of a turn it reports now is the user's "No" to what it asked.
    var refusesNow: Bool { isJustAfter(refusedAt) }
    private func isJustAfter(_ key: Date) -> Bool { key > lastSentAt && Date().timeIntervalSince(key) < 10 }

    /// Those whose turn a "No" to a permission ends, and whose report of that reads like the end of any turn: Crush's
    /// "done", Copilot's and Grok's "idle". Claude Code, Codex, Qwen Code, OpenCode and Kilo Code tell the two apart,
    /// and oh-my-pi, fx, Hermes and Muse go on with their turn.
    /// Limit: not on a host, where tmux swallows their reports.
    private static let endsAtNo: Set = ["copilot", "crush", "grok"]
    /// Whether that is one of theirs. Crush reports only the first of several in a row, but its forms are told apart.
    /// What a command of the user's made it ask is none.
    var endsAtNo: Bool {
        Self.endsAtNo.contains(agent.id) && !isUsers
            && (agent.id == "crush" ? dialog.menu?.isForm == false : !dialog.isOwnQuestion)
    }

    /// Notes what a permission of theirs was answered. In Grok's terminal Esc is no answer yet, so a "Yes" may follow.
    mutating func noteAnswer(_ answer: String?) {
        guard endsAtNo, let answer else { return }
        refusedAt = AgentMenu.isNo(answer) ? Date() : .distantPast
    }

    /// Whether the turn is over and only its subagents go on, which no key of the agent's ends. Esc would take Codex
    /// back into what was said, Kilo's keys do nothing, and Grok's would be on its way to quit it.
    /// Limit: a Stop amid a turn of Codex's leaves them at work too, and the row says so.
    fileprivate var onlyHelpersWork: Bool {
        kept.holding && !waits && ![Session.claudeAgent, "opencode"].contains(agent.id)
    }
}
