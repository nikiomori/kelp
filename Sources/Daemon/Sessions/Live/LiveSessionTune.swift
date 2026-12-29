import AgentData
import Agents
import Core
import Foundation

extension LiveSession {
    /// What the chat runs with, as its screen says. `start` also reads the lines it opened with.
    func setupOnScreen(start: Bool) -> ChatSetup {
        let (end, all) = state.withLock { st in (st.screen(256 << 10), start ? st.screen(Self.ringLimit) : "") }
        let opened = ClaudeScreens.start(all)
        return ChatSetup(model: opened?.model, effort: opened?.effort, mode: ClaudeScreens.mode(end))
    }

    /// What another agent runs with, as its screen says, or said before a menu was over it. nil while it starts, half
    /// drawn.
    func setupOnScreen(of tuning: AgentTuning) -> ChatSetup? {
        let now = startedUp ? tuning.shown(on: shown()) : nil
        return state.withLock { st in
            st.runsWith = now ?? st.runsWith
            return st.runsWith
        }
    }

    /// Whether the agent asks the user something: a screen of its own that Kelp has open is a menu too.
    var asksTheUser: Bool { !state.withLock(\.tuning) && asksSomething }

    // Claude Code takes these keys while it works too, and over a half-typed message. Each goes in only while what it's
    // for is on screen: what the agent asks takes that place at any moment, and the key would answer it.

    /// Changes the model, the effort or the mode with Claude Code's own keys, for this chat only.
    func tune(_ change: SessionTune) async throws -> Bool {
        // It may still be starting, or a message on its way in.
        guard try await soon(200, { takesKeys() }) else { return false }
        defer { state.withLock { $0.tuning = false } }
        if let mode = change.mode { return try await setMode(mode) }
        if let chosen = try await choose(change.model, change.effort) {
            _ = update { $0.chosen = chosen }
            return true
        }
        if models() != nil {   // never left open: the next Return there would save a choice for every new chat
            write(Data("\u{1B}".utf8))
            _ = try await soon(10) { models() == nil }
        }
        return false
    }

    private func takesKeys() -> Bool {
        state.withLock { st in
            guard st.startedUp, st.atPrompt else { return false }
            st.tuning = true
            return true
        }
    }

    /// Goes to `model`'s row on the model screen and to `effort`, and takes them for this chat with s: Return would
    /// save them for every new one, as /model does. nil when it couldn't be done.
    /// Limit: a window with no room for the effort's line keeps the effort it has.
    private func choose(_ model: String?, _ effort: String?) async throws -> ChatChoice? {
        write(Data("\u{1B}p".utf8))   // ⌥P
        guard try await soon(30, { models() != nil }) else { return nil }
        var at = models()
        if let model {
            let first = at?.row
            while let row = at?.row, row.lowercased() != model.lowercased() {
                at = try await press("\u{1B}[B")
                if at?.row == first { return nil }   // once round
            }
        }
        if let effort, at?.effort != effort {
            let levels = ClaudeScreens.efforts
            guard let to = levels.firstIndex(of: effort), let from = at?.effort.flatMap(levels.firstIndex) else {
                return nil
            }
            for _ in 0..<abs(to - from) where at?.effort != effort {   // a model may lack one between
                at = try await press(to > from ? "\u{1B}[C" : "\u{1B}[D")
            }
            guard at?.effort == effort else { return nil }
        }
        guard let at, models() == at else { return nil }
        let said = ClaudeScreens.modelsSet(shown())
        write(Data("s".utf8))
        guard try await soon(20, { models() == nil }) else { return nil }
        if ClaudeScreens.asksAgain(shown()) {
            write(Data("\r".utf8))
            guard try await soon(20, { !ClaudeScreens.asksAgain(shown()) }) else { return nil }
        }
        guard !state.withLock({ $0.waits }) else { return nil }   // a question came first
        var set = said
        _ = try await soon(10) {
            set = ClaudeScreens.modelsSet(shown())
            return set != said
        }
        return ChatChoice(model: set.last ?? model, effort: at.effort)
    }

    /// Presses a key on the model screen. Returns the screen it changed to, nil when nothing changed or it's gone.
    private func press(_ key: String) async throws -> ClaudeScreens.Models? {
        guard let before = models() else { return nil }
        write(Data(key.utf8))
        return try await soon(20) { models() != before } ? models() : nil
    }

    /// ⇧⇥ goes round the modes the chat has.
    private func setMode(_ mode: ChatSetup.Mode) async throws -> Bool {
        let first = modeShown()
        var now = first
        while let at = now, at != mode {
            write(Data("\u{1B}[Z".utf8))
            guard try await soon(20, { modeShown() != at }) else { return false }
            now = modeShown()
            if now == first { return false }
        }
        return now == mode
    }

    /// nil while the agent asks something: ⇧⇥ would allow it.
    private func modeShown() -> ChatSetup.Mode? {
        state.withLock { $0.waits || $0.menuOpen() } ? nil : ClaudeScreens.mode(shown())
    }

    private func models() -> ClaudeScreens.Models? { ClaudeScreens.models(shown()) }

    private func shown() -> String {
        guard let size = pty.size else { return "" }
        return Log.session.attempt("reading an agent's screen") {
            try Screen.text(of: state.withLock { $0.drawn }, cols: size.cols, rows: size.rows)
        } ?? ""
    }
}

// OpenCode 2 and Kilo, which Kelp's plugin in them changes.
extension LiveSession {
    /// What the chat runs with: the newest of what its screen says, what was picked last, and what its record says
    /// (`read`, up to the message of `said`). nil when the plugin hasn't said what there is.
    func setup(_ files: TuningFiles, _ read: ChatSetup?, said: Date) -> ChatSetup? {
        guard let offers = files.offers else { return nil }
        let turned = max(files.changed, state.withLock(\.lastInputAt) ?? .distantPast)
        // The screen is read again only when something may have changed that line: a message, a key in the terminal, a
        // pick or the first list. After the last three it may take a moment to be drawn.
        let isDue = state.withLock { st in
            st.seen.looked < max(turned, said)
                || st.seen.looked < turned.addingTimeInterval(2) && st.seen.size != st.logSize
        }
        if isDue { _ = see(files.agent, offers.said) }
        let seen = state.withLock(\.seen), isSeen = seen.at > max(said, seen.picked?.at ?? .distantPast)
        var setup = read ?? ChatSetup()
        if !isSeen, let picked = seen.picked, picked.at > said { setup.follow(picked) }
        return files.agent.setup(
            setup, now: isSeen ? seen.runs : nil, pick: files.pick, offers.listed, asleep: !startedUp)
    }

    /// Looks at the screen now. nil when it can't be told from it.
    private func see(_ agent: PluginTuning, _ offers: PluginTuning.Offers) -> PluginTuning.Runs? {
        let now = Date(), size = state.withLock(\.logSize), runs = agent.runs(on: shown(), offers)
        state.withLock { st in
            (st.seen.looked, st.seen.size) = (now, size)
            if let runs { (st.seen.runs, st.seen.at) = (runs, now) }
        }
        return runs
    }

    /// What the agent that goes on in a copy of the conversation is to run with. nil when that isn't known.
    func pickAgain(_ files: TuningFiles) -> PluginTuning.Pick? {
        let now = files.offers.flatMap { see(files.agent, $0.said) } ?? state.withLock(\.seen.runs)
        return .init(again: files.pick, now)
    }

    /// Whether OpenCode, as it starts, has yet to take what was picked for the chat: what is said waits for that.
    func hasPick(_ session: Session) -> Bool {
        session.agent == "opencode" && TuningFiles(session, in: logURL.deletingLastPathComponent())?.pick != nil
    }

    /// Hands `change` to the plugin. Kilo takes it with its next message, OpenCode at once, and its screen shows it.
    /// Something picked in that terminal and not sent yet may stand in front there, unseen until then: once that shows,
    /// the plugin gets the change again and is told of it.
    func pick(_ change: SessionTune, _ files: TuningFiles, in conversation: String?) async throws -> Bool {
        guard let offers = files.offers?.said else { return false }
        for _ in 0..<2 {
            let now = see(files.agent, offers), choice = ChatChoice(change, after: files.pick?.due(now))
            try files.put(.init(choice, in: conversation, over: now))
            if files.agent == .kilo { return true }
            state.withLock { $0.seen.picked = choice }
            func isLast() -> Bool { state.withLock(\.seen.picked) == choice }
            guard try await soon(50, { files.pick == nil }) else {
                if isLast() {
                    state.withLock { $0.seen.picked = nil }
                    try files.put(nil)
                }
                return false
            }
            var seen: PluginTuning.Runs?
            let isShown = try await soon(20) {
                seen = see(files.agent, offers)
                return seen?.has(choice) == true || !isLast()
            }
            if isShown || seen == nil { return true }
        }
        return false
    }
}
