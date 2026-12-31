import Agents
import Core
import Foundation

// A dialog of the agent's own that the user left open over its field ("/config", "/model"). No agent tells of it. What
// is typed then is lost in it, and the Return may change a setting. The field is known by what stands before the cursor
// in it ("❯"), as it was when a message last stood there, and a menu with numbers by those.
// OpenCode and Kilo hide the cursor under what asks something by itself (a new version, a plan's limit). Kelp
// types nothing into such a box. Once it is told, a message closes it as it does any question (`SessionStop`).
// Limit: not known until this kelpd has sent the agent something, nor in tmux on a host, nor of one that a key (⌃R)
// opened while the agent worked. It is typed as ever then.

/// A dialog that may be open: what to call it, by the command that opened it, since when it could be, whether the field
/// under it is empty, and whether the agent works beneath it.
struct LeftOpen { let name: String, since: Date, overEmpty: Bool, atWork: Bool }

extension LiveSession.State {
    /// A line sent with Return.
    mutating func sent(_ text: String, isTyped: Bool = false) {
        (lastSent, lastSentAt, nextDue) = (text, Date(), nil)
        if let command = SentCommand(text, at: lastSentAt, isTyped: isTyped) { dialog.command = command }
        if inTurn { turnSent.append(text) }
    }
    /// nil while there can't be one: nothing opened one, or Kelp only guesses that the agent rests. A command does,
    /// sent since the last turn began, at once or when that is over, and one sent last of all may have before that: a
    /// goal goes on with a turn of its own beneath it. So may a key typed in the terminal since the turn ended, once
    /// the field is known: a command that is on its way still will tell by what. A menu that nothing came before since
    /// then is the agent's question.
    var leftOpen: LeftOpen? {
        let ended = record.statusAt ?? .distantPast, typed = lastInputAt ?? .distantPast
        let isNew = dialog.command.map { $0.at > record.turnAt ?? .distantPast } == true
        let command = isNew || dialog.command?.at == lastSentAt ? dialog.command : nil
        let last = max(typed, command?.at ?? .distantPast), atWork = record.status == .working
        guard readsDialogs, record.agent != "crush" || !atWork, kept.typing.isEmpty,
            atWork
                ? command != nil && atPromptOrMenu
                : restsForNow && record.guessed != true
                    && (menuOpen() ? last > ended : command != nil || dialog.mark != nil && typed > ended)
        else { return nil }
        return LeftOpen(
            name: command?.name ?? ProgramStatus.ask("question") ?? "",
            since: atWork || command != nil && !isNew ? last : max(last, ended), overEmpty: kept.boxEmpty,
            atWork: atWork)
    }
    /// Whether the Return after `text` waits until that stands in the field, which is known by it from then on. A short
    /// command fits in one row, and what is sent after it needs the mark. Crush's field is known without one.
    func shows(_ text: String) -> Bool {
        readsDialogs && record.agent != "crush" && dialog.mark == nil && dialog.command?.name == text
    }
    /// Its field has `mark` before the cursor.
    mutating func know(field mark: String) {
        if dialog.mark != mark { trail.add("its field is known by \"\(mark)\"") }
        dialog.mark = mark
    }
    /// Whether something came up over the field of an agent at rest that no command and no key brought there, or that a
    /// message waits for. It isn't told yet.
    var boxCame: Bool {
        kept.showedField && dialog.own == nil && startedUp && isAtRest && isAway && nothingAsks && leftOpen == nil
            && (!pendingPrompts.isEmpty || lastInputAt ?? .distantPast <= record.statusAt ?? .distantPast)
    }
    /// Tells it once it stayed for 2 s, still or not (OpenCode's offer of its plan moves all the time): an agent that
    /// starts, or draws its screen anew, hides the cursor for a moment.
    /// Limit: one that opens in the moments before the agent reads a Return takes that.
    mutating func tellBox() {
        guard boxCame, Date().timeIntervalSince(awaySince ?? lastOutputAt ?? .distantPast) > 2 else { return }
        dialog.own = LeftOpen(
            name: ProgramStatus.ask("question") ?? "", since: Date(), overEmpty: false, atWork: false)
        dialog.read = -1   // told from this look on
        trail.add("something is over its field, which has no cursor: what is sent waits")
    }
    /// Whether what is over the field of an agent at rest hides the cursor.
    fileprivate var isHiddenAtRest: Bool { kept.showedField && isAtRest && isAway }
    fileprivate var isAtRest: Bool { !waits && [.idle, .done, .error].contains(record.status) }
    /// Whether it printed nothing for a second, in which an agent at work draws the time it took or a sign that turns.
    fileprivate var isStill: Bool { Date().timeIntervalSince(lastOutputAt ?? .distantPast) > 1 }
}

extension LiveSession {
    /// Whether the agent's field takes what is typed now. A dialog over it gets one Esc. Another may reach the field,
    /// where it opens Claude Code's list of earlier messages. So what still stands then is the user's to close, and the
    /// text waits for that. When the Esc changed nothing there is no dialog. One that asks something gets none, nor one
    /// over an agent at work: it would reach the turn.
    func fieldTakes(_ left: LeftOpen?) -> Bool {
        let (isCrush, isOpen) = state.withLock { ($0.record.agent == "crush", $0.dialog.own != nil) }
        let isFree = { self.state.withLock { !$0.isBehind } }
        let note = { line in self.state.withLock { $0.trail.add(line) } }
        if isCrush { return isFree() && crushTakes() }
        if isOpen { return false }
        if let left, left.atWork {
            // A dialog is up a moment after its command.
            if look({ _ in Date() > left.since + 1.5 && isAtField(left) }) { return isFree() }
            if asksBack(left) { return false }
            // Without a dialog there may be no field either, while a command that began this turn does its work.
            let began = state.withLock { ($0.record.turnAt ?? .distantPast).timeIntervalSince(left.since) }
            if (0..<3).contains(began) { return isFree() }
            state.withLock { ($0.dialog.own, $0.dialog.read) = (left, -1) }   // told from the next look on
            note("a dialog of the agent's own is over its field, which works: what was sent waits")
            return false
        }
        // What was typed or sent last has 3 s to open something or to begin a turn, which an agent may be late to tell.
        // Before that it is done when its field is there and it printed nothing for a second.
        guard let left, Date() < left.since + 3 || !isAtField(left) else { return isFree() }
        let until = max(Date() + 1, left.since + 3)
        look(atMost: 10) { _ in
            let isIn = isAtField(left), isLate = Date() > until
            return state.withLock { !$0.isAtRest || (isLate ? isIn || $0.isStill : isIn && $0.isStill) }
        }
        guard !isAtField(left), state.withLock({ $0.isAtRest && $0.isStill }) else { return isFree() }
        if asksBack(left) { return false }
        // OpenCode and Kilo leave a command in their field that their version doesn't have (`runFromList`).
        if Self.ends(left.name, with: field()) {
            takeOut(left.name)
            if look({ _ in isAtField(left) }) {
                note("a command it didn't take was still in its field: taken out")
                return isFree()
            }
        }
        let shown = toCursor().suffix(8)
        pty.write(Data([0x1B]))
        if look({ _ in isAtField(left) }) {
            note("an Esc closed what was over its field")
            return isFree()
        }
        let rows = toCursor().suffix(8), isMenu = state.withLock { $0.menuOpen() || $0.isHiddenAtRest }
        guard isMenu || rows != shown && rows.last?.contains(/^[\s│┃]*[❯›>*!]\s*$/) == false else {
            note("an Esc closed nothing: its field looks different now")
            return true
        }
        state.withLock { ($0.dialog.own, $0.dialog.read) = (left, -1) }   // told from the next look on
        note("a dialog of the agent's own is over its field, also after an Esc: what was sent waits")
        return false
    }

    /// The dialog that `fieldTakes` found, until the field is back.
    func ownDialog() -> AgentMenu? {
        guard let own = state.withLock(\.dialog.own) else { return nil }
        if !isAtField(own) || state.withLock(\.isAway) { return .terminals(own.name) }
        state.withLock { $0.dialog.own = nil }
        return nil
    }

    /// Whether the cursor is in the agent's field, as far as that can be told.
    private func isAtField(_ left: LeftOpen) -> Bool {
        let (mark, isMenu) = state.withLock { ($0.dialog.mark, $0.menuOpen() || $0.isHiddenAtRest) }
        if isMenu { return false }
        guard let mark else { return true }
        let rows = toCursor()
        return rows.isEmpty || Self.isField(rows, after: mark, isEmpty: left.overEmpty)
    }

    /// Whether the last of `rows`, where the cursor is, is one of the field: `mark` and nothing else in an empty one.
    /// ↑ leaves an old message there, and the mark stands before its first row, or before each when it is a bar.
    static func isField(_ rows: [String], after mark: String, isEmpty: Bool) -> Bool {
        let rows = rows.reversed().map(signs), isBar = mark.allSatisfy { "│┃".contains($0) }
        guard !mark.isEmpty, !isEmpty else { return rows.first == mark }
        for row in rows {
            if row.hasPrefix(mark) { return !isBar || !row.hasPrefix(mark + " ") }
            if isBar || row.allSatisfy({ " ─━▔▁╭╮╰╯┌┐└┘│┃".contains($0) }) { return false }
        }
        return false
    }

    /// What stands in the agent's field before `text`, all of which is in `row`, the one the cursor is in. nil when
    /// more than that is there, such as a picture, or when the text is in a dialog.
    static func mark(before text: String, in row: String) -> String? {
        let (row, text) = (signs(row), signs(text))
        guard !text.isEmpty, row.hasSuffix(text),
            !row.dropLast(text.count).contains(where: { $0 == " " || $0.isLetter || $0.isNumber })
        else { return nil }
        return String(row.dropLast(text.count))
    }

    /// `row` without its spaces, but one for four and more in a row: a dialog's cursor is that far from the bar of a
    /// message behind it. An agent has another sign before its field in another mode: they count as one.
    private static func signs(_ row: String) -> String {
        var signs = "", spaces = 0
        for sign in row.drop(while: \.isWhitespace) {
            spaces = sign.isWhitespace ? spaces + 1 : 0
            if spaces == 4 { signs.append(" ") }
            if spaces == 0 { signs.append("❯›*!".contains(sign) ? ">" : sign) }
        }
        return signs
    }
}
