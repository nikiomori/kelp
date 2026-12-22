import AgentData
import Core
import Foundation

extension LiveSession {
    /// What the chat runs with, as its screen says. `start` also reads the lines it opened with.
    func setupOnScreen(start: Bool) -> ChatSetup {
        let (end, all) = state.withLock { st in (st.screen(256 << 10), start ? st.screen(Self.ringLimit) : "") }
        let opened = ClaudeScreens.start(all)
        return ChatSetup(model: opened?.model, effort: opened?.effort, mode: ClaudeScreens.mode(end))
    }

    /// Changes the model, the effort or the mode on Claude Code's own screens, checking each before it presses a key.
    func tune(_ change: SessionTune) async throws -> Bool {
        try state.withLock { st in
            guard st.startedUp, st.readyForText(submits: change.mode == nil), st.record.status != .working else {
                throw RPCError.invalidParams(
                    "Not changed: the agent is busy, or its prompt has text that isn't sent. Try again after.")
            }
            st.tuning = true
        }
        defer { state.withLock { $0.tuning = false } }
        if let mode = change.mode { return try await setMode(mode) }
        // Never left open: the next Return there would save a choice for every new chat.
        let done: Bool
        do {
            done =
                if let model = change.model { try await setModel(model) } else {
                    try await setEffort(change.effort ?? "")
                }
        } catch {
            write(Data("\u{1B}".utf8))
            throw error
        }
        if !done { try await press("\u{1B}", wait: .milliseconds(300)) }   // a key right behind it would be Option's
        return done
    }

    // Each screen is read whole as it opens and the keys to the choice are counted from there, because a key redraws
    // only the cells it changed. What Claude Code answers says whether they landed right.

    private func setModel(_ model: String) async throws -> Bool {
        guard let screen = try await open("/model") else { return false }
        var found = ClaudeScreens.steps(to: model, screen)
        if found == nil {
            // A letter that was in its place already isn't printed again ("4. onnet"): the whole screen has them all.
            found = try await printed(until: { ClaudeScreens.steps(to: model, $0) != nil }, after: redraw)
                .flatMap { ClaudeScreens.steps(to: model, $0) }
        }
        guard let steps = found else { return false }
        for _ in 0..<steps { try await press("\u{1B}[B") }
        return try await press("s") { $0.contains("Set model to") }?.lowercased().contains(model.lowercased()) == true
    }

    /// The arrows stop at either end, so the lowest effort is a known place to count from.
    private func setEffort(_ effort: String) async throws -> Bool {
        let levels = try await open("/effort").map(ClaudeScreens.efforts) ?? []
        guard let steps = levels.firstIndex(of: effort) else { return false }
        for key in Array(repeating: "\u{1B}[D", count: levels.count) + Array(repeating: "\u{1B}[C", count: steps) {
            try await press(key)
        }
        return try await press("s") { $0.contains("Set effort level to \(effort)") } != nil
    }

    /// ⇧⇥ goes round the modes the chat has.
    private func setMode(_ mode: ChatSetup.Mode) async throws -> Bool {
        var seen: [ChatSetup.Mode] = []
        while seen.count < ChatSetup.Mode.allCases.count {
            let shown = try await press("\u{1B}[Z") { ClaudeScreens.mode($0) != nil }
            guard let now = shown.flatMap(ClaudeScreens.mode) else { return false }
            if now == mode { return true }
            if seen.contains(now) { return false }
            seen.append(now)
        }
        return false
    }

    /// Opens a screen with a slash command. nil when it isn't the one with a choice for this chat only.
    private func open(_ command: String) async throws -> String? {
        // Return right behind the text is taken as a pasted newline.
        try await press(command, wait: .milliseconds(300))
        return try await press("\r") { $0.contains(ClaudeScreens.sessionOnly) }
    }

    private func press(_ keys: String, wait: Duration = .milliseconds(80)) async throws {
        write(Data(keys.utf8))
        try await Task.sleep(for: wait)
    }

    private func press(_ keys: String, until done: (String) -> Bool) async throws -> String? {
        try await printed(until: done) { write(Data(keys.utf8)) }
    }

    /// What was printed since `act`, once `done` says it's all there. nil after 3 s without it.
    private func printed(until done: (String) -> Bool, after act: () -> Void) async throws -> String? {
        let from = state.withLock { $0.logSize }
        act()
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(50))
            // One space between words, however the cursor got from one to the next.
            let text = state.withLock { $0.screen(max(0, $0.logSize - from)) }
                .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            if done(text) { return text }
        }
        return nil
    }
}
