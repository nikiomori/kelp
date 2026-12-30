import Agents
import Core
import Foundation

// Answers from outside the terminal: a menu's, key by key, and one a hook waits for.

extension LiveSession {
    /// Steers an armed menu answer, on every tick. It reads the latest menu render and presses Enter only when the
    /// cursor sits on the wanted option.
    func steer() {
        let key = state.withLock { state -> (String, UUID?)? in
            guard let st = state.steering else { return nil }
            if Date().timeIntervalSince(st.since) > 30 || (st.questionId != nil && st.questionId != state.menuID) {
                state.steering = nil
                return nil
            }
            guard Date().timeIntervalSince(st.lastKey) > 0.7 else { return nil }
            let screen = state.menuScreen()
            // The dialog it was armed for has to be the one on screen, at every key: another menu is never pressed.
            if let must = st.screen,
                must.firstMatch(in: screen, range: NSRange(screen.startIndex..., in: screen)) == nil || state.typedYet
            {
                state.steering = nil
                return nil
            }
            guard let option = AgentManifest.AutoAnswer.optionAtCursor(screen) else { return nil }
            if st.choose.firstMatch(in: option, range: NSRange(option.startIndex..., in: option)) != nil {
                state.steering = nil
                state.dialogSettled = true
                return ("\r", st.questionId)
            }
            state.steering?.lastKey = Date()
            return ("\u{1B}[B", st.questionId)   // menus wrap, so stepping down always reaches it
        }
        // Queue the menu key after any pending text and its Enter.
        if let (key, menuID) = key { write(Data(key.utf8), menuID: menuID) }
    }

    /// Answers the menu the agent shows (a permission request) from outside the terminal — a notification's Allow,
    /// Deny or This Session.
    /// The cursor is walked to the option and Enter pressed only there (see `steer`). Returns nil when no such menu is
    /// on screen, or it isn't the one `question` was about, so a banner left from before never answers what came after
    /// it.
    func choose(_ answer: String, to question: String? = nil, menuID: UUID? = nil) -> Session? {
        // Of one its hook told, only the menu says it is on the screen, and it may not (`AgentMenu.read(_:told:)`).
        if state.withLock({ $0.dialog.menu != nil || $0.menuFollows && $0.record.tmux == nil }) {
            return pick(answer, to: question, menuID: menuID)
        }
        return state.withLock { state in
            if let menuID, state.menuID != menuID || state.kelpQuestion != nil { return nil }
            if let question, !state.asksOnly(question) { return nil }
            let inTmux = state.record.tmux != nil,
                screen = inTmux ? StartupQuestion.optionsOnLines(state.menuScreen()) : state.menuScreen()
            let pattern =
                switch answer {   // "allow" isn't "Yes, and don't ask again"
                case "allow": #"^(\d+\.\s*)?(Yes|Allow|Approve)\b((?!,)|, (proceed|allow once|just this once)\b)"#
                case "deny": #"^(\d+\.\s*)?(No|Deny|Reject)\b"#
                // Only an answer kept for this chat: Claude Code's "… during this session", Codex's "… for this command
                // in this session" or "… for these files". "Don't ask again for npm test commands" is saved for good.
                case "session": #"^(\d+\.\s*)?Yes\b.*(\b(during|in|for) this (session|conversation)|for these files)\b"#
                // one of its answers, by its label
                default: #"^(\d+\.\s*)?"# + NSRegularExpression.escapedPattern(for: answer) + #"\s*$"#
                }
            let lines = screen.split(whereSeparator: \.isNewline).map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: " ❯›>"))
            }
            guard AgentManifest.AutoAnswer.optionAtCursor(screen) != nil,
                let re = try? NSRegularExpression(pattern: pattern),
                lines.contains(where: { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil })
            else { return nil }
            state.approval = nil
            // tmux sends only the cells that changed, so the option a moving cursor reaches can't be read, and the
            // option's number picks it instead.
            let option = lines.first { re.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
            if inTmux, let number = option?.prefix(while: \.isNumber), !number.isEmpty {
                write(Data(number.utf8), menuID: menuID)
            } else {
                state.steering = (re, Date(), .distantPast, nil, menuID)
            }
            state.detector.input()
            state.record.unread = false
            // A "No" ends the turn: the screen says so.
            if state.saysItself {
                state.interruptArmed = (Date(), "")
                if state.answeredOne() { state.detector.override(.working, because: "an answer from a notification") }
            } else {
                state.detector.answered()
            }
            return state.sync() ?? state.record
        }
    }

    /// Gives the question read off the screen the user's own words: in its row for them, or as a prompt after its "No"
    /// to a permission. Before the first prompt they wait for the answer when there is no such row. Returns false when
    /// it takes none. A picture with them goes to the agent's field, so not into such a row. What it asks before it
    /// does what a command says takes none either: they are a message, which waits.
    func say(_ words: String, to question: String) throws -> Bool {
        let (shown, starts, asked) = state.withLock { ($0.dialog.menu, !$0.typedYet, $0.record) }
        if state.withLock(\.asksForCommand) {
            try submit(words, enter: true)
            return true
        }
        let isPlan = state.withLock { $0.dialog.before == .done }   // its turn is over: nothing is denied
        guard let shown else { return false }
        let isPlain = words.unicodeScalars.count <= shown.ownLimit && SentPictures(words).files.isEmpty
        if shown.ownWords != nil, isPlain {
            return pick(words, own: true, to: question, menuID: nil) != nil
        }
        guard !shown.isForm else { return false }
        if !starts {
            guard pick("deny", to: question, menuID: nil) != nil else { return false }
            if !isPlan { note(asked, denied: true) }
        }
        try submit(words, enter: true)
        return true
    }

    /// Take the hook's answer while the same question is current, then update its session before a new hook can run.
    func answeredThroughHook(_ question: String?, take: (UUID) -> Bool) -> Bool {
        state.withLockUnchecked { state in
            guard state.kelpQuestion == nil, question.map(state.asksOnly) ?? true, take(state.menuID) else {
                return false
            }
            state.detector.input()
            state.record.unread = false
            _ = state.answeredOne()
            state.detector.override(.working, because: "an answer from Kelp, through its hook")
            _ = state.sync()
            return true
        }
    }
}
