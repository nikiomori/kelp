import Agents
import Core
import Foundation

/// Typing into a session: what holds text back (a trust question, a startup menu, text queued before it), answering an
/// agent's menu, and sending text as text.
extension LiveSession {
    /// Whether the session asks the user something an agent's keys would answer: a question it said it asks
    /// (`.waiting`, or a dialog a hook counted that nothing answered yet, `asked`), "trust this folder?" or a numbered
    /// menu on screen, said or not. An agent may not type into such a session (`typesInto`, an agent's attach).
    var asksSomething: Bool {
        state.withLock { $0.waits || $0.asked || $0.trustQuestionOpen() || $0.menuOpen() }
    }
}

extension LiveSession.State {
    func trustQuestionOpen() -> Bool { !dialogSettled && StartupQuestion.trustAsked(screen(4000)) }

    /// Whether a numbered menu with its cursor is on screen ("❯ 1. Use this and all future MCP servers"). The input
    /// box's own "❯" is followed by text, not "1.", and once a menu is answered the newer cursor belongs to the input
    /// box. A message that begins with a number has that mark too, and on a full screen is drawn again without the box,
    /// so the drawn screen has the last word.
    func menuOpen() -> Bool { StartupQuestion.menuOpen(menuScreen()) && !inputBoxIsLast }

    private var inputBoxIsLast: Bool {
        guard let size, !isDrawing else { return false }
        return Log.session.attempt("looking for the input box") {
            StartupQuestion.inputBoxIsLast(on: try Screen.text(of: drawn, cols: size.cols, rows: size.rows))
        } ?? false
    }

    /// Whether a hook, or an agent in tmux on a host, says it's asking something, whether or not a menu can be read,
    /// because typed text's Enter would answer it. So does one that reports itself (Pi's "Trust project folder?"). A
    /// terminal's program doesn't: what is sent to it may be the answer.
    var asks: Bool {
        waits && !onlyHelpersAsk
            && (reportsTurns || asksBack || record.reportedBy != nil && (record.isAgent || record.typed != nil))
    }

    /// Whether the session's status comes from the agent turn by turn: hooks, or what they write in tmux on a host
    /// (`Hooks.hostSettingsJSON`).
    var reportsTurns: Bool { hooked || record.tmux != nil }
    /// `reportsTurns`, and the agent really does report. Hooks that stayed silent, or an agent on a host with no hooks
    /// there, are read off the screen instead. Code that waits for a status to come, instead of reading one, asks this.
    var saysItself: Bool { reportsTurns && detector.hooked }

    /// The output a menu is read from: the last bytes, or, when it's asking or being answered, around the last cursor. TUIs
    /// redraw only what changed, and Claude Code blinks a dot beside the tool a dialog is about, which takes the menu out of
    /// the last bytes in 20 s or so while it's still on screen.
    func menuScreen() -> String {
        let reach = ring.suffix(LiveSession.menuReach)
        let cursor =
            reach.range(of: Data("❯".utf8), options: .backwards) ?? reach.range(of: Data("›".utf8), options: .backwards)
        guard asks || (hooked && steering != nil), let mark = cursor else { return screen(1500) }
        let around = max(reach.startIndex, mark.lowerBound - 1500)..<min(reach.endIndex, mark.upperBound + 1500)
        return StatusDetector.stripANSI(String(decoding: reach[around], as: UTF8.self))
    }

    /// Whether nothing on screen would take typed text's Enter as an answer: no question or numbered menu is open
    /// (their default is usually "Yes": trusting a project, its new MCP servers, a permission), no menu is being
    /// answered, and no unread draft is in the input box. For text that's sent (`submits`), the user must also have
    /// nothing typed and unsent, because the Enter would send their half line. A resting agent about to be opened again
    /// (`ChatReopening`) doesn't get it: it's for the one that comes. What waited for an answer goes in first.
    func readyForText(submits: Bool, closes: Bool = false) -> Bool {
        let opensAgain = AgentTuning.due(record) != nil && [.done, .idle, .error].contains(record.status)
        return !kept.draftWaiting && !(submits && (opensAgain || !kept.typing.isEmpty)) && !answerCame
            && (atPrompt || closes && leftOpen != nil)
    }
    /// The same for what the user sends. A message goes in over a menu that they left open too: it closes that
    /// (`fieldTakes`).
    func takes(draft: Bool) -> Bool { readyForText(submits: !draft, closes: !draft) }

    /// Whether the agent's prompt is what takes keys, with something typed in it or not.
    var atPrompt: Bool { atPromptOrMenu && !menuOpen() }
    /// The same, or a menu with numbers is over it, which nothing told.
    var atPromptOrMenu: Bool { nothingAsks && !isAway }
    /// The same, or what the user opened there hides its field.
    var nothingAsks: Bool {
        steering == nil && !dialog.isClosing && !dialog.saysSignIn && !tuning && answersDue == 0 && !asks
            && !trustQuestionOpen()
    }

    /// Whether the agent takes `text` as soon as it shows it: Claude Code, but for a command or an "@" file, whose list
    /// opens a moment later. Codex reads an Enter that quickly follows typing as a part of a paste.
    func showsTextAtOnce(_ text: String) -> Bool {
        record.agent == Session.claudeAgent && !text.hasPrefix("/") && !text.contains("@")
    }

    /// Whether `question` is what the session asks now.
    func asksNow(_ question: String) -> Bool { record.status == .waiting && record.summary == question }

    /// Whether a child's report can be typed now. It waits until the agent rests at an empty prompt, because in a turn
    /// its Enter could land on a dialog that opened meanwhile, which nobody sent it to answer. ↑ leaves an old prompt
    /// in the box with nothing typed.
    func takesReport() -> Bool {
        !reports.isEmpty && pendingPrompts.isEmpty && [.done, .idle, .error].contains(record.status)
            && (kept.boxEmpty || !typedYet)
            && readyForText(submits: true)
    }
}

extension LiveSession {
    /// Starts the PTY, so output and status start flowing.
    func start() {
        state.withLock { $0.size = pty.size }
        pty.start()
    }

    /// A terminal's size (`session.resize`). While a redraw has the program a row shorter, it's the size the redraw
    /// gives back, once the program read the shrink: `kelp attach` sends its size as it attaches, just as `repaint`
    /// shrinks (first the frame it was made with, then its laid-out one), and applying that there undid the shrink
    /// before the program read it, so a reopened tab kept what the cut-off history left blank.
    func resize(cols: UInt16, rows: UInt16) {
        state.withLock { st in
            if st.redrawBack == nil {
                apply(cols: cols, rows: rows, &st)
            } else {
                st.redrawBack = (cols, rows)
            }
        }
    }

    /// Under the state's lock, so a redraw's restore and a terminal's size can't cross.
    private func apply(cols: UInt16, rows: UInt16, _ st: inout State) {
        st.redrawUntil = Date().addingTimeInterval(1)
        st.size = (cols, rows)
        pty.resize(cols: cols, rows: rows)
    }

    /// Makes the program repaint for a terminal just attached to history the ring cut off. A full-screen program
    /// (Claude Code, Codex) paints only the cells that changed, so what it drew before the cut (the prompt's frame, the
    /// mode line) would stay blank there.
    func repaint() {
        guard state.withLock({ $0.ring.count >= Self.ringLimit }) else { return }
        redraw()
    }

    /// Makes the program in front paint its whole screen again (Reset Terminal, a terminal attached to cut-off
    /// history). A SIGWINCH at the same size does nothing: programs read the size and see no change. Shrinking by a row
    /// and back does, on a host behind ssh too. The size comes back once the program printed something after the
    /// shrink, at least 0.1 s and at most 1 s later: a SIGWINCH that comes before the program handled the first is
    /// read as one with it, at the size it already had, and a busy Mac can keep a program from it for longer than
    /// 0.1 s. A size from the terminal in between is the one given back (`resize`).
    /// Limit: a program that prints all along gets its size back after 0.1 s, whether it has read the shrink or not.
    func redraw() {
        let printed = state.withLock { st -> Int? in
            guard st.redrawBack == nil, let size = pty.size, size.rows > 1 else { return nil }   // one at a time
            st.redrawBack = size
            apply(cols: size.cols, rows: size.rows - 1, &st)
            return st.logSize
        }
        if let printed { restore(unless: printed, checks: 10) }
    }

    private func restore(unless printed: Int, checks: Int) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [self] in
            let waits = state.withLock { st -> Bool in
                guard let back = st.redrawBack else { return false }
                if checks > 1, st.logSize == printed { return true }
                st.redrawBack = nil
                apply(cols: back.cols, rows: back.rows, &st)
                return false
            }
            if waits { restore(unless: printed, checks: checks - 1) }
        }
    }

    /// Queues a task's text (a launch prompt), typed once the program is ready, as a paste, so a leading "!" or "/" is
    /// text.
    func queuePrompt(_ prompt: String, draft: Bool = false) {
        state.withLock { state in
            state.pendingPrompts.append((prompt, draft, true))
            state.sawFirstPrompt = true
        }
    }

    /// Takes text sent from outside (`session.send`: `kelp send`, review comments), one gate for all of it. It is typed
    /// now when the program is ready for it, or else queued and typed once it is, in the order sent, none overtaking
    /// another. Text to send while the user has typed part of a line is refused, because its Enter would send their
    /// line too, and queued it would wait on a line they may never finish. Text that isn't sent (a reference, a draft)
    /// goes in beside theirs.
    func submit(_ text: String, enter: Bool) throws {
        try state.withLock { state in
            if enter, !state.kept.typing.isEmpty {
                throw RPCError.halfTyped(
                    "Not sent: the prompt has text you typed and haven't sent. Send it or clear it (⌃U), then try again."
                )
            }
            if !enter, callbacks.say != nil { throw RPCError.invalidParams("A bot has no prompt to put a draft in.") }
            // Woken with a message still to go in, it goes on with that one.
            if text == Session.goOnText, state.pendingPrompts.contains(where: { !$0.draft }) { return }
            // A dialog of the user's over an agent at work is no question of its turn: words wait for that to end, as
            // they do without the dialog.
            if enter, ClaudeCommands.parse(text) == nil,
                state.dialog.before == .working,
                state.asksForCommand || state.dialog.menu?.wayOut != nil && state.dialog.menu?.isProgram == false
            {
                state.record.next = (state.record.next ?? []) + [text]
                return emit(state.record)
            }
            if enter, state.sentLine() { emit(state.record) }   // `kelp wait --for prompt` waits from here
            if callbacks.say != nil
                || state.startedUp && state.pendingPrompts.isEmpty && !state.beginsTurn
                    && state.takes(draft: !enter)
            {
                type(text, enter: enter, paste: false, &state)
            } else {
                state.pendingPrompts.append((text, !enter, false))
            }
        }
    }

    /// Whether the program takes pastes (bracketed paste): it told the terminal so.
    var takesPastes: Bool { state.withLock { $0.kept.pasteMode } }

    /// Queues a child's news, typed when `takesReport` says so; nothing the agent does until then loses it. Returns
    /// false when the session no longer runs and what it owes has been taken, so the report has to wait in the store.
    func report(_ text: String) -> Bool {
        state.withLock { state in
            guard !state.final, !state.letGo, !state.record.isTerminal else { return false }
            state.reports.append(text)
            return true
        }
    }

    /// Takes what the session is owed (`State.owed`), which it no longer holds afterwards.
    func takeOwed() -> [OwedInput] {
        state.withLock { state in
            defer {
                state.kept.unheard.removeAll()
                state.pendingPrompts.removeAll()
                state.reports.removeAll()
            }
            return state.owed
        }
    }

    /// Gives back what was kept while the session didn't run, typed once it's ready as if it had just come.
    func giveBack(_ owed: [OwedInput]) {
        state.withLock { state in
            state.pendingPrompts += owed.filter { !$0.report }.map { ($0.text, $0.draft, $0.paste) }
            state.reports += owed.filter(\.report).map(\.text)
        }
    }

    /// Types text into the agent now (the gate is `submit`). Multi-line text goes as a bracketed paste so TUIs don't
    /// submit each line. Call it inside `state.withLock`: the write is queued under it, so the order of these calls is
    /// the order typed.
    /// `paste` sends the text as a paste even when it starts with a "!" or "/" (an issue title), which is text then,
    /// not a mode or command. Without it such a line is typed as keys, so `kelp send <id> /compact` still runs the
    /// command.
    /// `from` says whose words they are (`TurnRights`), and `answers` that they go into the row a menu has for them.
    /// What an agent is told never answers a question of its own: a paste goes by one that opens meanwhile, no Enter
    /// follows, and it is typed again once that is answered (`keepBack`).
    /// Limit: a question that opens after the Enter, before the agent has read that, takes it for an answer. The text
    /// gets another (`enterAgain`).
    func type(
        _ text: String, enter: Bool, paste: Bool, from: TypedFrom = .user, answers: Bool = false,
        _ locked: inout State
    ) {
        let left = locked.leftOpen, wasEmpty = locked.kept.boxEmpty || !locked.typedYet
        locked.detector.input()
        locked.typedYet = true
        locked.inputs += 1
        if enter {
            locked.kept.boxEmpty = true
            locked.expectHook(after: text)
            switch from {
            case .user:
                locked.kept.turnRights.userSent()
                if locked.record.role == .overview { locked.kept.shownPictures.sent(text) }
            case .report: locked.kept.turnRights.reportSent()
            case .goOn: locked.kept.turnRights.continued()
            case .command: break
            }
            locked.sent(text)   // what the turn it starts is named after, or a turn running hears
        } else {
            locked.kept.draftWaiting = true
        }   // a draft is left for the user to read and send
        if let say = callbacks.say { return sends.async { say(text) } }
        let said = OwedInput(session: locked.record.id, text: text, draft: !enter, paste: paste, typed: true)
        if from == .user, !answers, said.isMessage, Session.readsTurns(of: locked.record.agent) {
            locked.kept.unheard.append(said)
        }
        let takesPastes = locked.kept.pasteMode, notOwn = locked.notOwn(in: text)
        var text = Self.typeable(text)
        // Text not to be sent (a draft, such as an issue's text) goes to a program that takes no pastes as one line,
        // because each newline would submit a line of it, and nothing should go before the user presses Return.
        if !enter, !takesPastes { text = text.replacingOccurrences(of: "\n", with: " ") }
        let isSaid = takesPastes && !answers && locked.record.isAgent
        let isShown = enter && isSaid && [Session.claudeAgent, Session.codexAgent, "grok"].contains(locked.record.agent)
        let isQuick = locked.showsTextAtOnce(text), typed = text
        let sent = TypedText(said: said, from: from, notOwn: notOwn, text: typed, wasEmpty: wasEmpty)
        // One after another, Enter included: two quick sends must arrive as text, Enter, text, Enter, not text, text,
        // Enter, Enter.
        locked.inputsInFlight += 1
        sends.async { [weak self] in
            guard let self else { return }
            defer { state.withLock { $0.inputsInFlight -= 1 } }
            if isSaid { enterAgain() }   // or what was sent before would go in with this
            if isSaid, !takeOutLeftover(), enter {
                return state.withLock { $0.hold(typed, of: sent, isNext: false) }
            }
            // A program that never asked for pastes (a plain line reader) has no modes to trip: it gets the text as is.
            let (rest, given, isHeld) = takesPastes ? give(typed, isSaid: isSaid, over: left) : (typed, 0, false)
            if isHeld { return state.withLock { $0.hold(rest, of: sent, isNext: rest != typed) } }
            let keys = takesPastes ? Self.keys(rest, notOwn: notOwn, paste: paste, isSaid: isSaid) : rest
            let before = isSaid ? beforeCursor() : "", printed = state.withLock(\.logSize)
            pty.write(Data(keys.utf8))
            guard enter else { return }
            pty.waitForWrites()
            let inRow = answers && waitForAnswer(typed)
            // Without its mark there, the cursor isn't in the agent's field, unless pictures just filled the first row.
            let row = isShown && (given > 0 || before.contains(/^[\s│┃]*[❯›>*!]/)) ? before : nil
            if !answers { waitForText(rest, in: row, isQuick: isQuick) }
            let inField = isSaid ? isInField(rest, over: before, since: printed) : nil
            let goes = state.withLock { state in
                guard inRow || state.takesEnter(after: typed, answers: answers, inField: inField) else { return false }
                state.dialog.holds = 0
                return true
            }
            guard goes else {
                let isPasted = isSaid && (rest.isEmpty || keys != rest)
                return keepBack(rest, of: sent, isPasted: isPasted, inField: inField == true)
            }
            if isSaid, said.isMessage { state.withLock { $0.dialog.entered = (rest, Date()) } }
            pty.write(Data("\r".utf8))
            waitForDialog(after: typed)
        }
    }

    /// Writes bytes into the program after anything Kelp is still typing (`sends`), so a key never lands between a
    /// send's text and its Enter.
    func write(_ data: Data, menuID: UUID? = nil) {
        let answers = TerminalReplies.isReply(data)
        sends.async { [state, pty] in
            guard let menuID else { return pty.write(data, answers: answers) }
            let check = { @Sendable (send: () -> Int) -> Int? in
                state.withLockUnchecked { $0.menuID == menuID && $0.kelpQuestion == nil ? send() : nil }
            }
            pty.write(data, guardedBy: check)
        }
    }

    /// For a hand-over, stops taking input (a caller is refused, not told it went in), then waits until what was taken
    /// is written to the program (a program that doesn't read is given up on after `within` seconds).
    func drainInput(within seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        _ = letGo()
        while state.withLock({ $0.inputsInFlight }) > 0, Date() < end { usleep(10_000) }
        sends.sync {}
        while pty.queued.withLock({ $0 }) > 0, Date() < end { usleep(10_000) }
    }

    /// Text from elsewhere (an issue, a recipe, a review comment) as plain text: no escape sequences and no control keys but
    /// newlines and tabs. An issue body with ESC[201~ would end the paste, then Return, Shift-Tab or "!cmd" would act as keys.
    static func typeable(_ text: String) -> String {
        String(
            String.UnicodeScalarView(
                text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.filter { scalar in
                    scalar == "\n" || scalar == "\t"
                        || !(scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value))
                }))
    }
}
