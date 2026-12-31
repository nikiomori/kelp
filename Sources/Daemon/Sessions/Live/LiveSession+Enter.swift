import Agents
import Core
import Foundation

// The Enter after a text: when it is pressed, and what becomes of the text when a question came up that would take it
// for an answer, usually "Yes".

/// A text that was given to `LiveSession.type`: whose words it is, what in it isn't the user's own (`wrote`), all of it
/// as it is typed, and whether the field was empty before.
struct TypedText { let said: OwedInput, from: TypedFrom, notOwn: [String]?, text: String, wasEmpty: Bool }

extension LiveSession.State {
    /// Whether nothing came up on screen since a send's `text` went in. A dialog that opens in those moments would take
    /// the send's Enter as its answer, usually "Yes". The text's own first line next to the input box's cursor ("❯ 1.
    /// fix the tests") isn't a menu, and nothing is one while the text stands there whole (`inField`, by `isInField`),
    /// however the agent draws its lines. Words that answer (`answers`) are in a menu's own row for them, after its
    /// ">".
    func takesEnter(after text: String, answers: Bool = false, inField: Bool? = nil) -> Bool {
        guard steering == nil, answers || !asks, !trustQuestionOpen() else { return false }
        if let inField { return inField }
        guard menuOpen(), let option = AgentManifest.AutoAnswer.optionAtCursor(menuScreen()) else { return true }
        return text.hasPrefix(answers ? option.replacing(/^\d+\.\ >\ */, with: "") : option)
    }

    /// Whether these agents' cursor is in their field, and nowhere else: in a turn, and at rest once this run of the
    /// agent has shown it there (`noteField`), as one may start without. Crush hides it at rest only when its keys go
    /// elsewhere. Copilot and Qwen Code hide it also without the focus.
    private var fieldHasCursor: Bool {
        guard record.agent != "crush" else { return true }
        return hidesCursorOverField && (kept.showedField || [.working, .waiting].contains(detector.status))
    }
    private var hidesCursorOverField: Bool { ["opencode", "kilo", "grok"].contains(record.agent) }

    /// Looks whether the last `count` bytes such an agent printed show its field: the cursor is there once a frame is
    /// whole, with the field's mark before it. As they start they may show it for a moment on a screen that is empty.
    /// Limit: not Grok's, which may hide it at rest without the focus too. That wasn't tried.
    mutating func noteField(in count: Int) {
        awaySince = isAway ? awaySince ?? Date() : nil
        guard !kept.showedField, readsDialogs, hidesCursorOverField, record.agent != "grok", let size,
            ring.suffix(count + 8).range(of: Self.frameEnd) != nil,   // it may be cut in two
            let end = ring.range(of: Self.frameEnd, options: .backwards),
            Self.lastSaid(of: "25", in: ring[..<end.lowerBound]) == UInt8(ascii: "h")
        else { return }
        let row = Log.session.attempt("looking for an agent's field") {
            try Screen.toCursor(
                of: historyModes.restore + ring[..<end.upperBound], cols: size.cols, rows: size.rows
            ).last
        }
        kept.showedField = row??.contains { !$0.isWhitespace } == true
    }

    /// Whether the agent's field is away, told by the cursor. They hide it while they ask something, and as they draw,
    /// so what is drawn whole counts. The question of any other is a numbered menu.
    var isAway: Bool {
        guard fieldHasCursor, let end = ring.range(of: Self.frameEnd, options: .backwards) else { return false }
        return Self.hidesCursor(ring[..<end.lowerBound])
    }

    /// Whether it was away at any time since `size` bytes were printed (`logSize`): a question that a program answers
    /// comes and goes in a blink.
    func wasAway(since size: Int) -> Bool {
        guard fieldHasCursor else { return false }
        var drawn = ring.suffix(max(0, logSize - size))
        while let end = drawn.range(of: Self.frameEnd) {
            if Self.hidesCursor(drawn[..<end.lowerBound]) { return true }
            drawn = drawn[end.upperBound...]
        }
        return false
    }

    private static var frameEnd: Data { Data("\u{1B}[?2026l".utf8) }
    /// Whether the agent is in the middle of drawing its screen.
    var isDrawing: Bool { Self.lastSaid(of: "2026", in: ring) == UInt8(ascii: "h") }
    private static func hidesCursor(_ drawn: Data) -> Bool { lastSaid(of: "25", in: drawn) == UInt8(ascii: "l") }
    /// "h" when `mode` was switched on last, "l" when it was switched off.
    private static func lastSaid(of mode: String, in drawn: Data) -> UInt8? {
        let last = drawn.range(of: Data("\u{1B}[?\(mode)".utf8), options: .backwards)
        return last.flatMap { drawn[$0.upperBound...].first }
    }

    /// Whether what is typed now goes to something the agent asks, told yet or not.
    var isBehind: Bool { !takesEnter(after: "") || isAway }

    /// The agent says that it took up what was sent: its turn begins, or failed. Words that stand in its field from
    /// then on were given back, as OpenCode does it at its provider's limit. They get no second Enter, and after a turn
    /// that failed the next text goes in without them.
    /// Limit: of several that were sent in that turn, the last is taken to be the one.
    mutating func tookUp(as status: AgentStatus) {
        guard status == .error || status == .working && record.status != .waiting else { return }
        dialog.entered = nil
        if status == .error { dialog.leftover = lastSent }
    }

    /// Notes that a send's Enter wasn't pressed: its text is a draft for the user now, and no line went in for a hook
    /// to answer.
    mutating func enterHeld() {
        kept.boxEmpty = false
        kept.draftWaiting = true
        lineSentUp = nil
    }

    /// Keeps `text`, what is left to type of `typed`, until the question that came up is answered. Then it goes in as
    /// whose it was: ahead of what was sent after it when a part of it is in already (`isNext`), or else behind what is
    /// kept.
    mutating func hold(_ text: String, of typed: TypedText, isNext: Bool) {
        let said = typed.said
        kept.unheard.removeAll { $0.text == said.text }
        // What was typed of it is taken out of the field again, but for a picture.
        kept.boxEmpty = kept.boxEmpty && typed.wasEmpty && text == typed.text
        lineSentUp = nil
        if said.draft { kept.draftWaiting = false }
        trail.add("a question is open, or the user types: what was sent waits")
        switch typed.from {
        case .user:
            if let notOwn = typed.notOwn { kept.ownWords.append(.init(text: text, pasted: notOwn)) }
            pendingPrompts.insert((text, said.draft, said.paste), at: isNext ? 0 : pendingPrompts.count)
        case .report: reports.insert(text, at: 0)
        case .goOn: record.continueAt = Date()
        case .command: break
        }
    }
}

extension LiveSession {
    /// Keeps a text back whose Enter a question would take. What was pasted (`isPasted`) went by it, or stands in the
    /// field that Claude Code and oh-my-pi have beside a question, where it is in the way of the answer: it is taken
    /// out there, and typed again after the answer. Something that is in the way for the fourth time only looks like a
    /// question: then the text is a draft for the user, as what was typed as keys is.
    func keepBack(_ text: String, of typed: TypedText, isPasted: Bool, inField: Bool) {
        let isHeld = state.withLock { state in
            guard isPasted, state.dialog.holds < 3 else {
                state.enterHeld()
                return false
            }
            state.dialog.holds += 1
            state.dialog.leftover = inField ? nil : text
            state.hold(text, of: typed, isNext: true)
            return true
        }
        if isHeld, inField { takeOut(text) }
    }

    /// Takes out what a question left in the agent's field, or the agent gave back as its turn failed (`tookUp`),
    /// before the next text goes in. Words that were in it as the question opened are there again a moment after the
    /// answer, and they are typed again, or the user took them back. It goes by what the field shows now, because the
    /// agent may have dropped them. Returns false, with all as it is, once the user typed there or presses keys: then
    /// it's theirs.
    func takeOutLeftover() -> Bool {
        let (leftover, inputs, isGivenBack) = state.withLock {
            ($0.isBehind ? nil : $0.dialog.leftover, $0.inputs, $0.record.status == .error)
        }
        guard let leftover else { return true }
        let isThere = { Self.ends(leftover, with: self.field()) }
        let isTheirs = { self.state.withLock { !$0.kept.typing.isEmpty || $0.inputs != inputs } }
        look(atMost: isGivenBack ? 0 : 1) { _ in isThere() || isTheirs() }
        if isTheirs() { return false }
        state.withLock { $0.dialog.leftover = nil }
        if isThere() {
            takeOut(leftover)
            look { _ in !isThere() }
        }
        return true
    }

    func takeOut(_ text: String) { pty.write(Data(repeating: 0x7F, count: text.utf16.count)) }

    /// Presses Enter once more for a message that is still in the agent's field: the agent made a line break of the
    /// first, a question that opened just then took it, or the agent wasn't up yet. A second later, once it has printed
    /// something and asks nothing, the text ends its field, or stands over the empty line that the Enter made, and
    /// nobody typed or pressed Stop since. An empty field gets none, and neither do other words.
    func enterAgain() {
        let sent = state.withLock { state -> String? in
            guard let (text, at) = state.dialog.entered, state.lastOutputAt ?? at > at,
                Date().timeIntervalSince(at) >= 1, state.takesEnter(after: text), !state.isAway, !state.tuning,
                !state.dialog.isClosing
            else { return nil }
            state.dialog.entered = nil
            return state.lastInputAt ?? .distantPast < at ? text : nil
        }
        guard let sent else { return }
        var rows = toCursor()
        if rows.last?.allSatisfy(\.isWhitespace) == true { rows.removeLast() }   // an empty field has its mark
        guard Self.ends(sent, with: Self.field(rows.last ?? "")),
            state.withLock({ $0.takesEnter(after: sent, inField: true) })
        else { return }
        state.withLock { $0.trail.add("what was sent is still in its field: Enter once more") }
        pty.write(Data("\r".utf8))
    }

    /// The time between a send's text and its Enter: 0.3 s for the program to read the text and for a dialog opening
    /// just then to show. On a busy Mac it reads later. Claude Code and Codex make an Enter that they read together
    /// with the text one more line of it, Codex also one within 0.1 s of it, and Grok first opens what it has to ask,
    /// which takes the Enter. What they draw meanwhile (a logo that blinks) says nothing, so with `row`, all that stood
    /// before the cursor in their field, Enter waits until the text has stood there for a moment, 3 s at the most. One
    /// that takes a text as soon as it shows it gets Enter then (`isQuick`).
    /// Limit: any other gets it after 0.3 s, read or not, but for a first command (`State.shows`). Six of them, held
    /// still for a second, lost nothing by it.
    func waitForText(_ text: String, in row: String?, isQuick: Bool) {
        var last = row, since = ContinuousClock.now
        let isFirst = state.withLock { $0.shows(text) }
        look { isTime in
            guard let row else { return isTime && (!isFirst || Self.ends(text, with: field())) }
            let now = beforeCursor()
            if now != last { (last, since) = (now, .now) }
            let isText = Self.ends(text, with: Self.field(now))
            if isQuick, isText { return true }
            // Something else than before is a part of the text, with more to come, or the text in the agent's own way.
            // After a picture sent alone there is no text.
            return isTime && (now != row || text.isEmpty) && since.duration(to: .now) >= .seconds(isText ? 0.15 : 0.3)
        }
    }

    /// Whether `text` went into the agent's field. It didn't when that is away, or was since `size` bytes were printed,
    /// and the text isn't there a moment after it is back, or once the question is told, unless more stands there than
    /// before (`row`). nil when the screen doesn't say. What Crush doesn't tell of has a cursor too, and a program that
    /// it opened just then prints what it gets, but the list that a command opens is what takes its Enter.
    func isInField(_ text: String, over row: String, since size: Int) -> Bool? {
        if !State.isCommand(text), overCrushsField() != nil { return false }
        let isThere = {
            let row = self.beforeCursor()
            guard Self.ends(text, with: Self.field(row)), !self.state.withLock(\.isAway) else { return false }
            if let mark = Self.mark(before: text, in: row) { self.state.withLock { $0.know(field: mark) } }
            return true
        }
        if isThere() { return true }
        guard state.withLock({ $0.isAway || $0.wasAway(since: size) }) else { return nil }
        var back: ContinuousClock.Instant?
        look { _ in
            let (isAway, asks) = state.withLock { ($0.isAway, $0.asks) }
            back = isAway ? nil : back ?? .now
            return isThere() || asks || back.map { $0.duration(to: .now) >= .seconds(0.3) } == true
        }
        return isThere() ? true : state.withLock(\.isAway) || beforeCursor() == row ? false : nil
    }

    /// The same for words that answer: until the menu's row for them shows them. Returns whether it does.
    func waitForAnswer(_ words: String) -> Bool {
        look { isTime in
            // Copilot prints the words alone, without their row.
            isTime
                && (state.withLock { $0.takesEnter(after: words, answers: true) }
                    || Self.ends(words, with: field().replacing(/^\d+\.\ ?/, with: "")))
        }
    }

    /// Looks every 0.05 s whether `isThere`, which is told when 0.3 s are over, for 3 s at the most.
    @discardableResult
    func look(atMost seconds: Double = 3, _ isThere: (_ isTime: Bool) -> Bool) -> Bool {
        let start = ContinuousClock.now
        repeat {
            Thread.sleep(forTimeInterval: 0.05)
            if isThere(start.duration(to: .now) >= .seconds(0.3)) { return true }
        } while start.duration(to: .now) < .seconds(seconds)
        return false
    }
}
