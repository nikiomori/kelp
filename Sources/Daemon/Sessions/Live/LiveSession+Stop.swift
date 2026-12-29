import Agents
import Core
import Foundation

// Stopping an agent with its own keys, and what some do with a message they were stopped over before its first word
// (`AgentManifest.GivesBack`): it stands in their own field again, where the next message would be glued to it.

extension SessionStop: AsyncHandled {
    static let agents = AgentAccess.none   // the user's Stop; an agent asks the user, or ends the session it started
    var fence: Fence { Fence(actsOn: id, answersQuestion: true) }
    func handle(_ permissions: PermissionWaits) async throws -> String? {
        guard let session = permissions.live[id] else { return nil }
        // Over a permission Kilo's key only opens a field for what to do instead. Its plugin turns the permission down.
        if session.snapshot.agent == "kilo",
            session.answeredThroughHook(nil, take: { _ in permissions.answerPermission(id, "deny") })
        {
            return nil
        }
        return try await session.stop(takes: takes)
    }
}

extension LiveSession {
    /// Presses the keys that stop the turn, or the first of them for what the agent asks: it closes that. oh-my-pi's
    /// own question takes two, as the first only leaves its form. Returns whether the agent's field is to be looked at
    /// then (`takeBack`): nothing else is typed until it was.
    private func pressStop() -> Bool {
        let over = overCrushsField()   // now: once that is gone, its Esc would reach the turn
        let (keys, looks) = state.withLock { st -> ([String], Bool) in
            // Before its first prompt an agent asks whether to start at all, and the key would quit it.
            guard st.waits ? st.typedYet : st.record.status == .working,
                // Pressed once more as it stops, ⌃C would be on its way to quit it. Marked here, for a double click.
                Date().timeIntervalSince(st.stopKeyAt) >= 2
            else { return ([], false) }
            st.stopKeyAt = Date()
            let looks =
                !st.tuning && st.record.status == .working && st.agent.givesBack != nil && st.kept.typing.isEmpty
            if looks { st.tuning = true }
            let wayOut = [over?.wayOut].compactMap(\.self)
            guard st.waits else { return (wayOut + st.agent.stopKeys, looks) }
            // The turn that a dialog is over goes on. The one that waits for a program is stopped.
            if st.isCrushsUntold {
                return (wayOut + (over?.isProgram == true && st.isAtWork ? st.agent.stopKeys : []), looks)
            }
            let times = st.agent.id == "omp" && !st.record.asksPermission ? 2 : 1
            return (st.agent.stopKeys.prefix(1).flatMap { Array(repeating: $0, count: times) }, looks)
        }
        for key in keys {
            userInput(Data(key.utf8))
            sends.async { [pty] in   // what comes sooner is read as one key with it: Esc and "/" as ⌥/
                pty.waitForWrites()
                Thread.sleep(forTimeInterval: 0.15)
            }
        }
        return looks
    }

    /// Stops the turn, or closes what the agent asks. A message the agent took back for it leaves its field, and with
    /// `takes` the chat too: its words are returned.
    @discardableResult
    func stop(takes: Bool = false) async throws -> String? {
        // The key would close the model screen (`tune`).
        if state.withLock(\.tuning) { _ = try await soon(30) { !state.withLock(\.tuning) } }
        return pressStop() ? try await takeBack(takes) : nil
    }

    /// Stops the turn of a chat whose tab closes. The keys are on their way when this returns, before any typed next,
    /// unless Kelp has the model screen open.
    func stopClosing() {
        if state.withLock(\.tuning) {
            _ = Task { try await stop() }
        } else if pressStop() {
            _ = Task { try await takeBack(false) }
        }
    }

    private func takeBack(_ takes: Bool) async throws -> String? {
        defer { state.withLock { $0.tuning = false } }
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

    /// The message sent last, once it stands in the agent's field again.
    private func givenBack() async throws -> (text: String, at: Date)? {
        let sent = state.withLock { (text: $0.lastSent, at: $0.lastSentAt) }
        guard !sent.text.isEmpty else { return nil }
        return try await soon(10) { Self.ends(sent.text, with: field()) } ? sent : nil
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

    /// Its words, when it stands in the agent's field. Crush begins the second row of a text and the next with ":::".
    func field() -> String { Self.field(beforeCursor()) }
    static func field(_ row: String) -> String {
        words(row.drop { $0.isWhitespace || "❯›>*╰─│┃:".contains($0) })
    }

    /// Whether `row` of the field is the last of `text`, or stands for something pasted in it. The pictures a message
    /// begins with stand as marks before its words ("[Image #1] Look"). oh-my-pi's marks are a sign with a number, by
    /// its symbols: emoji, a Nerd Font's, or letters.
    static func ends(_ text: String, with row: String) -> Bool {
        !row.isEmpty
            && (words(text).hasSuffix(row.replacing(/^((\[Image #?\d+\]|(📷|\u{F03E}|img) #\d+) ?)+/, with: ""))
                || row.contains(/\[(Pasted|Paste|Image)\b[^\]]*\]$|(^|\ )(📷|📄|\u{F03E}|\u{F15C}|img|txt) #\d+$/))
    }
    private static func words(_ text: some StringProtocol) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
