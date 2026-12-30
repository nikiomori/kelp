import Agents
import Core
import Foundation

// What Crush doesn't tell. It reports a permission, its form and a sign-in, but not what it asks once its turn is over,
// nor a dialog of its own over its field ("/compact" opens two), nor that it waits for the user of a program it opened
// in a terminal. What is typed then would answer the one and be words for the others.

extension LiveSession.State {
    /// Whether what Crush asks, if it asks anything, is something it doesn't tell (`AgentMenu.crushs(untold:)`). While
    /// it works that matters only to words that wait to go in, and to a program.
    var isCrushsUntold: Bool {
        guard record.agent == "crush" else { return false }
        if dialog.before != nil { return true }
        guard !waits else { return false }
        return isOver || dialog.answered == nil && (!pendingPrompts.isEmpty || dialog.program != nil)
    }

    /// Whether its turn is over, also one that is held for the agents it sent.
    private var isOver: Bool { [.idle, .done, .error].contains(record.status) || kept.holding }

    /// Whether its turn isn't over, though what only its screen shows may have put that aside.
    var isAtWork: Bool { (dialog.before ?? record.status) == .working && !kept.holding }

    /// Whether to look for that on its screen: its cursor is away, words wait, a program runs, or what went in last may
    /// have opened a dialog, which is drawn by now. One that the user opens in the terminal is theirs.
    /// Limit: a program that the user opens while the agent works is told too.
    var crushMayAsk: Bool {
        guard isCrushsUntold, inputsInFlight == 0 else { return false }
        return isAway || !pendingPrompts.isEmpty || isAtWork && dialog.program != nil
            || lastSentAt > lastInputAt ?? .distantPast && Date().timeIntervalSince(lastOutputAt ?? started) > 1
    }

    /// Whether words wait that would go in now if Crush's field had the keys: the user took them to its chat or its
    /// sidebar, and presses none now.
    var isFieldLeft: Bool {
        guard record.agent == "crush", !waits, !letGo, steering == nil, !tuning, inputsInFlight == 0,
            kept.typing.isEmpty, !kept.draftWaiting, Date().timeIntervalSince(lastInputAt ?? .distantPast) > 2
        else { return false }
        let hasNext = turnEnded && (record.next?.count ?? 0) > (record.nextHeld ?? 0)
        let rests = isOver && (kept.boxEmpty || !typedYet)
        return (!pendingPrompts.isEmpty || rests && (hasNext || !reports.isEmpty)) && isAway
    }

    /// Looks through the last `count` bytes an agent printed for what it asks without telling. Crush draws a program's
    /// title once, and only a word of that again as it hands the program over: its screen is looked at from then on.
    mutating func noteDrawn(_ count: Int) {
        noteSignIn(in: count)
        guard record.agent == "crush" else { return }
        let drawn = ring.suffix(count + 200)
        guard drawn.range(of: Data("running".utf8)) != nil,
            StatusDetector.stripANSI(String(decoding: drawn, as: UTF8.self)).contains(/●\ *running\b/)
        else { return }
        dialog.program = logSize
    }

    /// No program is on the screen that was read last.
    mutating func programEnded() {
        if let drawn = dialog.program, drawn <= dialog.read { dialog.program = nil }
    }

    /// Whether `state`, which Crush reports as its turn ends and as its terminal gets the focus, changes nothing yet:
    /// what only its screen shows stands until that ends it. Nothing waits for a program any more then.
    mutating func restsBehindDialog(_ state: String) -> Bool {
        guard record.agent == "crush", let before = dialog.before, ["idle", "done", "error"].contains(state),
            dialog.menu?.isProgram != true
        else { return false }
        if before == .working { dialog.before = state == "error" ? .error : .done }
        return true
    }
}

extension LiveSession {
    private func crushsScreen() -> (text: String, atWork: Bool)? {
        let drawn = state.withLock { state in
            state.record.agent == "crush" ? state.size.map { (state.drawn, $0, state.isAtWork) } : nil
        }
        guard let (drawn, size, atWork) = drawn else { return nil }
        return Log.session.attempt("reading Crush's screen") {
            (try Screen.text(of: drawn, cols: size.cols, rows: size.rows), atWork)
        }
    }

    /// What is over Crush's field now without its telling, and would take what is typed.
    func overCrushsField() -> AgentMenu? {
        crushsScreen().flatMap { AgentMenu.crushs(untold: $0.text, atWork: $0.atWork) }
    }

    /// The messages that wait in Crush's own queue, by the count it shows: the last ones sent as it works. nil when it
    /// shows none. The first Esc of a stop drops them and does nothing else.
    /// Limit: a helper's report that waits there too counts as one.
    func crushsQueue() -> [String]? {
        guard let count = crushsScreen().flatMap({ AgentMenu.crushsQueue(on: $0.text) }) else { return nil }
        return state.withLock { state in
            state.turnSent.filter { OwedInput(session: "", text: $0).isMessage }.suffix(count)
        }
    }

    /// Whether one more Esc stops Crush's turn.
    func crushAsksAgain() -> Bool { crushsScreen().map { AgentMenu.crushAsksAgain(on: $0.text) } ?? false }

    /// Gives Crush's field the keys back once words wait for it. When that doesn't help they wait until the user does
    /// something there.
    func giveFieldBack() {
        let isLeft = state.withLock { state in
            if state.dialog.way != nil, !state.isAway { state.dialog.way = nil }
            return state.isFieldLeft
        }
        guard isLeft, let screen = crushsScreen(),
            let way = AgentMenu.wayToCrushsField(on: screen.text, atWork: screen.atWork)
        else { return }
        state.withLock { state in
            guard state.isFieldLeft, state.dialog.way != way else { return }
            state.dialog.way = way
            write(Data(way.utf8))
        }
    }

    /// Whether Crush's field takes what is typed now: nothing that it doesn't tell of is over it. A terminal in it has
    /// a cursor too, and what is typed there is lost, or goes to a program: the field gets the keys first.
    func crushTakes() -> Bool {
        guard let screen = crushsScreen() else { return true }
        guard AgentMenu.crushs(untold: screen.text, atWork: screen.atWork) == nil else { return false }
        let isInTerminal = { self.beforeCursor().contains(/^\ ?│/) }
        guard isInTerminal(), let way = AgentMenu.wayToCrushsField(on: screen.text, atWork: screen.atWork)
        else { return true }
        pty.write(Data(way.utf8))
        look(atMost: 1) { _ in !isInTerminal() }
        return true
    }

    /// Waits after a command's Enter until Crush has drawn what that opens: what is typed next would go into it.
    func waitForDialog(after text: String) {
        guard State.isCommand(text), state.withLock({ $0.record.agent == "crush" }) else { return }
        pty.waitForWrites()
        let printed = state.withLock(\.logSize)
        look { isTime in isTime && state.withLock(\.logSize) > printed }
    }
}
