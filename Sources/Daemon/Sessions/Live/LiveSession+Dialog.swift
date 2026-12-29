import AgentData
import Agents
import Core
import Foundation

// The question an agent has open in its terminal, for one whose hooks don't tell it, or tell it without its answers:
// read off the screen as it is drawn, shown with its answers wherever a question is, and answered with the agent's own
// keys.

extension LiveSession.State {
    /// What was read, and an answer on its way to it.
    struct Dialog {
        var menu: AgentMenu?
        /// The status the question put aside, when only the screen says it is asked.
        var before: AgentStatus?
        /// What the agent reported of it, when that says nothing and the menu's words stand in its place.
        var report: String?
        /// It is a sign-in, which only the terminal does.
        var isSignIn = false
        /// The answer the cursor is moved to, or words of the user's own, the question it is for and the words that was
        /// read with, what was on screen when the last key for it was pressed, and when.
        var goal: (answer: String, own: Bool, of: AgentMenu, told: [ToldAsk]?, seen: AgentMenu?, at: Date)?
        /// The question whose last key was pressed, and when: the agent takes a moment to take it off the screen.
        var answered: (menu: AgentMenu, at: Date)?
        var isClosing: Bool { goal != nil || answered.map { Date().timeIntervalSince($0.at) < 1 } == true }
        /// It wasn't on the screen at the last look, which a screen half drawn looks like too.
        var isMissing = false
        /// What was printed by the last look, and when the next may be.
        var read = -1, next = Date.distantPast
        /// When the question came that isn't told yet (`defers`).
        var since: Date?
        /// The agent wrote, as it started, that it has no account, and its screen hasn't lost those words since.
        /// Nothing is typed into it meanwhile. This and what is `held` are kept from one question to the next.
        var saysSignIn = false
        /// What waited to be typed, and is held over the chat's field since (`holdForAnswer`), and whether for a
        /// sign-in.
        var held: [(text: String, draft: Bool, paste: Bool)] = [], isForSignIn = false
        /// The words that were in the agent's field as a question opened before their Enter (`takeOutLeftover`).
        var leftover: String?
        /// The message whose Enter was pressed last, and when, until the field was looked at since (`enterAgain`).
        var entered: (text: String, at: Date)?
        /// How often in a row a text that was typed already was kept back for a question (`keepBack`).
        var holds = 0
        /// What was to give Crush's field the keys back (`giveFieldBack`). It is done once.
        var way: String?
        /// How much was printed as Crush last drew a program's title (`noteDrawn`), until none is on its screen.
        var program: Int?

        /// Whether `keys` pick one of its answers at once.
        func takes(_ keys: Data) -> Bool { menu?.options.contains { $0.key.map { Data($0.utf8) } == keys } == true }
    }

    private var readsDialogs: Bool { record.isAgent && record.bot == nil && record.tmux == nil }
    /// Whether what the agent asks is looked for on its screen: no hook told it with its answers, and Kelp isn't in its
    /// menus itself.
    private var looksForDialog: Bool {
        readsDialogs && steering == nil && !tuning && kelpQuestion == nil && record.questions == nil
            && (!asked || kept.reportAsked != nil || menuFollows)
    }
    /// Whether a hook told what the agent asks, and only its menu has the answers.
    var menuFollows: Bool { asked && kept.reportAsked == nil && agent.hooks?.menuFollows == true }
    /// The words for the menu on its screen. nil: the screen has them all. An answer goes on in those it was given in,
    /// though its question isn't among the open ones any more.
    fileprivate var menusWords: [ToldAsk]? {
        if let goal = dialog.goal { return goal.told }
        return menuFollows || !kept.toldAsks.isEmpty ? kept.toldAsks : nil
    }
    /// What `hook` tells of a question, for an agent whose menu comes after it.
    func toldAsk(_ hook: JSONValue?) -> ToldAsk? {
        agent.hooks?.menuFollows == true ? hook.flatMap(ToldAsk.init) : nil
    }
    /// Notes what a hook told. A form's tool tells it as it starts, and Qwen Code's permission hook tells it again.
    mutating func tells(_ ask: ToldAsk) {
        if !ask.isForm || !kept.toldAsks.contains(ask) { kept.toldAsks.append(ask) }
    }
    /// Whether the agent asks something, told to the row yet or not.
    var waits: Bool { record.status == .waiting || detector.status == .waiting }
    /// Whether that is Grok's plan. Grok says at once when it is answered, so no key is taken for an answer: Y copies
    /// it, Esc and ⌃C leave it there, and any other may be a letter of what is to change.
    var asksOfGroksPlan: Bool { waits && (dialog.report ?? record.summary) == AgentMenu.groksPlanReport }
    /// Whether that is a dialog of Claude Code's own.
    fileprivate var asksOfClaudesOwn: Bool { waits && (dialog.report ?? record.summary) == AgentMenu.claudesReport }
    /// Whether that is a sign-in: it reported one, or its screen shows it.
    var signsIn: Bool { waits && (dialog.isSignIn || dialog.menu?.isSignIn == true) }
    /// One on the screen is over at a key typed there, not before: an agent that draws on and on (Codex's logo in a
    /// wide window) pushes its words out of the output that is kept.
    private var signInStands: Bool { dialog.menu?.isSignIn == true && !typedYet }

    /// Looks for a sign-in in the last `count` bytes an agent printed, until something is typed into it, and all of its
    /// first half a minute: on a busy Mac a message may go in before it drew the sign-in.
    mutating func noteSignIn(in count: Int) {
        guard !typedYet || Date().timeIntervalSince(started) < 30, readsDialogs, !dialog.saysSignIn else { return }
        // With what came before, as the words may be cut in two.
        dialog.saysSignIn = StartupQuestion.saysSignIn(ring.suffix(count + 200), agent: agent.id)
    }

    /// Whether a question the agent reported, or its screen shows, isn't told yet. It is told once, with its answers,
    /// which a look or two at the screen finds; after a moment, or once that finds it has none, it goes without them.
    /// One over by then (a sign-in the agent says at every start, until it has read its key) isn't told at all.
    mutating func defers(_ status: AgentStatus) -> Bool {
        guard status == .waiting, looksForDialog, record.choices == nil, dialog.menu?.isSignIn != false,
            detector.reported || detector.source.hasPrefix("screen") || menuFollows
        else {
            dialog.since = nil
            return false
        }
        // Between two pages of a form the row says nothing: the next one is on its way.
        if dialog.since != .distantPast, dialog.goal != nil || dialog.answered != nil { dialog.since = Date() }
        let since = dialog.since ?? Date()
        dialog.since = since
        return Date().timeIntervalSince(since) < 1.2
    }

    /// An agent may ask without a word to its terminal before its first prompt, and as its turn ends (Codex, whether to
    /// build the plan it made). A menu that came of what was typed or sent since is the user's own (/model).
    private var asksUnsaid: Bool {
        guard readsDialogs, !answersItself else { return false }
        if crushMayAsk { return true }
        guard typedYet else { return record.status == .idle && (trustQuestionOpen() || menuOpen()) }
        guard record.status == .done, let ended = record.statusAt, Date().timeIntervalSince(ended) < 10 else {
            return false
        }
        return ended > max(lastInputAt ?? .distantPast, lastSentAt) && menuOpen()
    }
    /// Whether what is up after an answer is the agent's next question: it reported several as one and has said nothing
    /// since, or it may ask without a word. At any other time a numbered message above may look like one.
    private var asksOn: Bool {
        kept.reportAsked != nil || agent.hooks == nil && detector.hooked && detector.status == .working || asksUnsaid
    }
    /// Whether a tick has a question to read or an answer to give (`atRest`).
    var dialogAwaited: Bool {
        dialog.goal != nil || dialog.answered != nil || dialog.isMissing
            || logSize != dialog.read && (dialog.saysSignIn && !signInStands || asksUnsaid)
    }
    var drawn: Data { historyModes.restore + ring.suffix(LiveSession.ringLimit) }

    /// Returns what the screen is drawn from when it is time to look for a question. nil at any other time, and while
    /// the agent's hooks have told the question.
    mutating func dialogDue(now: Date = Date()) -> Data? {
        guard looksForDialog, !dialog.isSignIn, !signInStands, now >= dialog.next else { return nil }
        if dialog.goal == nil {
            guard !dialog.isClosing, logSize != dialog.read || dialog.answered != nil || dialog.isMissing,
                dialog.menu != nil || dialog.answered != nil || dialog.saysSignIn || waits || asksUnsaid
            else { return nil }
        }
        dialog.read = logSize
        dialog.next = now.addingTimeInterval(
            dialog.goal != nil ? 0.2 : dialog.menu == nil && dialog.program == nil ? 0.3 : 1)
        return drawn
    }

    /// Puts what was read on the record, `command` whole, and returns whether that changed anything.
    mutating func show(_ menu: AgentMenu?, command: String?) -> Bool {
        guard !dialog.isClosing else { return false }   // read before it was answered
        if let answered = dialog.answered {
            dialog.answered = nil   // still there: its key wasn't taken, so it is asked again
            guard waits || menu?.isSame(as: answered.menu) == true || menu != nil && asksOn else { return false }
        }
        guard let menu else {
            guard dialog.menu != nil || dialog.before != nil || dialog.saysSignIn else { return false }
            guard dialog.isMissing else {
                (dialog.isMissing, dialog.next) = (true, Date().addingTimeInterval(0.3))
                return false
            }
            (dialog.isMissing, dialog.saysSignIn) = (false, false)
            // Before its first prompt an agent has no turn to go back to.
            if let before = dialog.menu?.isSignIn == true ? .idle : dialog.before {
                record.summary = ""
                detector.override(before, because: "the question on its screen is over")
                _ = settled()
            } else if let report = dialog.report {
                record.summary = report   // it asks still, where only its terminal answers
            }
            dialogOver()
            return true
        }
        dialog.isMissing = false
        if dialog.menu?.isSame(as: menu) == true, record.asksWhole == command { return false }
        if !waits {
            dialog.before = record.status
            detector.override(.waiting, because: "a question on its screen")
        }
        // A report's words for it stay, since the row and its banner say them already. Some say nothing, and fx's have
        // the answers in them: "Q1 of 2: Which order? [1] Old [2] New".
        let empty = [
            "", ProgramStatus.ask("question"), ProgramStatus.ask("permission"), AgentMenu.crushsReport,
            AgentMenu.crushsQuestion, AgentMenu.groksPlanReport, AgentMenu.claudesReport
        ]
        if empty.contains(record.summary) || record.summary.contains(" [1] ") { dialog.report = record.summary }
        if dialog.before != nil || menusWords != nil || dialog.report != nil {
            record.summary = menu.question ?? menu.words.first ?? ProgramStatus.ask("question") ?? ""
        }
        if dialog.menu != nil { menuID = UUID() }   // its report, or its status, gave the first one its own
        (dialog.menu, dialog.saysSignIn) = (menu, menu.isSignIn)
        (record.choices, record.asksWhole) = (menu.isTerminals ? nil : menu.labels, command)
        record.choiceNotes = menu.options.allSatisfy(\.note.isEmpty) ? nil : menu.options.map(\.note)
        record.choiceKeys = menu.digits
        record.choiceAt = menu.isForm ? menu.options.firstIndex(where: \.marked) : nil
        // Over a question that a turn ends with stands what was said in that turn.
        let words = dialog.before == .done ? [] : menu.words.filter { $0 != record.summary && $0 != command }
        record.asksNote = words.isEmpty ? nil : words.joined(separator: "\n")
        return true
    }

    /// The row as it is once the question was answered. Whoever did was there: the turn it ended isn't news again.
    fileprivate mutating func settled() -> Session {
        _ = sync()
        if record.status != .waiting { record.unread = false }   // another question is
        return record
    }

    /// Something else answered the question (`SessionDecide`): it isn't asked again while the agent takes it off.
    mutating func dialogAnswered() {
        guard let menu = dialog.menu else { return }
        dialogOver()
        dialog.answered = (menu, Date())
    }

    /// An answer from Kelp to what a hook told. The agent's hooks say the rest, but for a "No" that ends the turn,
    /// which its screen says. What else it asks is told as that comes up (`defers`).
    fileprivate mutating func answeredInItsMenu() {
        detector.input()
        interruptArmed = (Date(), "")
        menuID = UUID()
        if answeredOne() {
            detector.override(.working, because: "an answer from Kelp")
        } else {
            (record.status, record.summary) = (.working, "")
        }
    }

    /// Forgets the question: it was answered, or is another now. One a hook told with its answers has its own end.
    mutating func dialogOver() {
        let left = readsDialogs && record.questions == nil && record.choices != nil   // by the agent's last run
        let told = !kept.toldAsks.isEmpty
        if !asked { kept.toldAsks = [] }
        guard dialog.menu != nil || dialog.before != nil || dialog.goal != nil || dialog.answered != nil || told || left
        else { return }
        dialog = Dialog(
            saysSignIn: dialog.saysSignIn, held: dialog.held, isForSignIn: dialog.isForSignIn,
            leftover: dialog.leftover, entered: dialog.entered, program: dialog.program)
        (record.choices, record.choiceNotes, record.choiceKeys, record.choiceAt) = (nil, nil, nil, nil)
        (record.asksWhole, record.asksNote) = (nil, nil)
    }
}

extension LiveSession {
    /// Tells a question not told yet (`defers`): its row is all the kelpd that takes the session over has.
    func tellNow() {
        state.withLock { st in
            st.dialog.since = .distantPast
            _ = st.sync()
        }
    }

    /// Whether the agent waits for a sign-in.
    var signsIn: Bool { state.withLock(\.signsIn) }

    /// Looks at the screen for a question, on every tick, or moves on to the answer picked for it.
    func readDialog() {
        state.withLock { if $0.holdForAnswer() { emit($0.record) } }
        giveFieldBack()
        guard let size = pty.size,
            let (drawn, told) = state.withLock({ st in st.dialogDue().map { ($0, st.menusWords) } })
        else { return }
        let read = menu(drawn, size, told)
        // A question whose answer didn't get through is asked again.
        if state.withLock({ $0.dialog.goal != nil }), !walk(read) { return }
        // The agent's file has all of a command its dialog cuts. One that can't be shown whole is the terminal's.
        let command =
            told == nil
            ? read.flatMap { Self.whole($0, callbacks.chatFile(self).map(OpenCall.commands) ?? []) } : read?.command
        let menu = read?.isCut == true && command == nil ? nil : read
        state.withLock { st in
            if st.show(menu, command: command) { emit(st.sync() ?? st.record) }
        }
    }

    private func menu(_ drawn: Data, _ size: (cols: UInt16, rows: UInt16), _ told: [ToldAsk]?) -> AgentMenu? {
        let (agent, start, isClaudes, isUntold, atWork) = state.withLock {
            (
                $0.agent.id, $0.dialog.saysSignIn ? $0.typedYet : nil, $0.asksOfClaudesOwn, $0.isCrushsUntold,
                $0.isAtWork
            )
        }
        return Log.session.attempt("reading a question off the screen") {
            let screen = try Screen.text(of: drawn, cols: size.cols, rows: size.rows)
            if let told { return AgentMenu.read(screen, told: told) }
            let signIn = start.flatMap { StartupQuestion.signIn(on: screen, agent: agent, typed: $0) }
            if isUntold {
                if !AgentMenu.hasProgram(on: screen) { state.withLock { $0.programEnded() } }
                return signIn ?? AgentMenu.crushs(untold: screen, atWork: atWork)
            }
            return signIn
                ?? AgentMenu.crushsForm(on: screen) { callbacks.chatFile(self).map(OpenCall.questions) ?? [] }
                ?? AgentMenu.read(screen, of: agent) ?? (isClaudes ? AgentMenu.claudes(screen) : nil)
        } ?? nil
    }

    /// The command `menu` asks about: of those with nothing come of them yet, the one it shows, or the only one. The
    /// words as they are shown when all of them are and the file has none. nil when some are missing, and for one that
    /// only its terminal answers: that is about no command.
    static func whole(_ menu: AgentMenu, _ open: [String]) -> String? {
        guard !menu.isTerminals, !menu.isNoCommand else { return nil }
        func flat(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        guard let shown = menu.command.map(flat) else {
            let said = flat(menu.words.joined())
            return open.last { said.contains(flat($0)) } ?? (open.count == 1 ? open[0] : nil)
        }
        return open.last { menu.isCut ? flat($0).hasPrefix(shown) : flat($0) == shown }
            ?? (menu.isCut ? nil : menu.command)
    }

    /// Gives the question read off the screen the user's own words: in its row for them, or as a prompt after its "No"
    /// to a permission. Before the first prompt they wait for the answer when there is no such row. Returns false when
    /// it takes none. A picture with them goes to the agent's field, so not into such a row.
    func say(_ words: String, to question: String) throws -> Bool {
        let (shown, starts, asked) = state.withLock { ($0.dialog.menu, !$0.typedYet, $0.record) }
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

    /// Answers the question read off the screen, if it is still the one there. nil when it isn't.
    func pick(_ answer: String, own: Bool = false, to question: String?, menuID: UUID?) -> Session? {
        let (drawn, told) = state.withLock { ($0.drawn, $0.menusWords) }
        guard let size = pty.size, let now = menu(drawn, size, told),
            let answer = own ? answer : now.option(for: answer)?.label
        else { return nil }
        let session = state.withLock { st -> Session? in
            guard let shown = st.dialog.menu, shown.isSame(as: now), menuID == nil || menuID == st.menuID,
                question == nil || question == st.record.summary, st.kelpQuestion == nil
            else { return nil }
            // Before its first prompt no turn goes on: "idle" after an answer there isn't one that ended.
            let before = st.dialog.before ?? (st.typedYet ? nil : .idle)
            st.dialogOver()
            st.dialog.goal = (answer, own, now, told, nil, Date())
            st.dialogSettled = true
            if st.menuFollows {
                st.answeredInItsMenu()
            } else if let before {
                st.record.summary = ""
                st.detector.override(before, because: "an answer from Kelp")
            } else {
                st.detector.input()
                st.detector.answered()
                // A "No" ends Claude Code's turn without a hook: its screen says so.
                if st.saysItself { st.interruptArmed = (Date(), "") }
            }
            return st.settled()
        }
        if session != nil { _ = walk(now) }
        return session
    }

    /// One step to the answer picked: its key, or the cursor a row nearer, and Return once it is there. Each key waits
    /// for the screen to show that the last one was taken, or Return could land a row too far. Returns whether the
    /// answer was given up: no key is taken, or another question is there.
    private func walk(_ menu: AgentMenu?) -> Bool {
        state.withLock { st in
            guard let goal = st.dialog.goal else { return false }
            let to = menu?.options.firstIndex { $0.label == goal.answer }
            let stuck = menu == nil || menu == goal.seen   // half drawn, or the key isn't taken yet
            if stuck, Date().timeIntervalSince(goal.at) < 2 { return false }
            guard let menu, !stuck, menu.isSame(as: goal.of), goal.own ? menu.ownWords != nil : to != nil else {
                // Words that found no row aren't lost: they are a message, which waits until nothing is asked.
                if goal.own { st.pendingPrompts.append((goal.answer, false, true)) }
                st.dialog.goal = nil
                return true
            }
            // The row for own words is under the answers.
            let at = menu.options.firstIndex(where: \.marked) ?? (menu.isTyping ? menu.options.count : nil)
            let key = to.flatMap { menu.options[$0].key ?? (at == $0 ? "\r" : nil) }
            if goal.own, menu.isTyping {
                type(goal.answer, enter: true, paste: false, answers: true, &st)
            } else if !goal.own, !menu.isAway, let key {
                write(Data(key.utf8))
            } else {
                let step = at ?? 0 < to ?? 0 ? "\u{1B}[B" : "\u{1B}[A"
                write(Data((menu.isAway ? "\t" : goal.own ? menu.ownWords ?? "" : step).utf8))
                st.dialog.goal = (goal.answer, goal.own, goal.of, goal.told, menu, Date())
                return false
            }
            // Words take longer: their Return waits for them to show.
            (st.dialog.goal, st.dialog.answered) = (nil, (menu, Date(timeIntervalSinceNow: goal.own ? 3 : 0)))
            return false
        }
    }
}
