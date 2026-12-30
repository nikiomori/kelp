import Agents
import Core
import Foundation

// A dialog of the agent's own that the user left open over its field ("/config", "/model"). No agent tells of it. What
// is typed then is lost in it, and the Return may change a setting. The field is known by what stands before the cursor
// in it ("❯"), as it was when a message last stood there, and a menu with numbers by those.
// Limit: not known until this kelpd has sent the agent something, nor in tmux on a host. It is typed as ever then.

/// A dialog that may be open: what to call it, by the command sent last, since when it could be, and whether the field
/// under it is empty.
struct LeftOpen { let name: String, since: Date, overEmpty: Bool }

extension LiveSession.State {
    /// nil while there can't be one that an Esc is safe for: the agent works, or Kelp only guesses that it doesn't. A
    /// menu with nothing typed or sent since the turn ended is the agent's question.
    var leftOpen: LeftOpen? {
        let rests = record.statusAt ?? .distantPast
        guard restsForNow, record.guessed != true, readsDialogs, kept.typing.isEmpty,
            menuOpen() ? max(lastInputAt ?? .distantPast, lastSentAt) > rests : dialog.mark != nil
        else { return nil }
        return LeftOpen(
            name: Self.isCommand(lastSent) ? lastSent : ProgramStatus.ask("question") ?? "",
            since: max(lastSentAt, rests), overEmpty: kept.boxEmpty)
    }
    /// Whether the Return after `text` waits until that stands in the field, which is known by it from then on. A
    /// command fits in one row, and what is sent after it needs the mark. Crush's field is known without one.
    func shows(_ text: String) -> Bool {
        readsDialogs && record.agent != "crush" && dialog.mark == nil && Self.isCommand(text)
    }
    fileprivate var isAtRest: Bool { !waits && [.idle, .done, .error].contains(record.status) }
}

extension LiveSession {
    /// Whether the agent's field takes what is typed now. A dialog over it gets one Esc. Another may reach the field,
    /// where it opens Claude Code's list of earlier messages. So what still stands then is the user's to close, and the
    /// text waits for that. When the Esc changed nothing there is no dialog.
    func fieldTakes(_ left: LeftOpen?) -> Bool {
        let (isCrush, isOpen) = state.withLock { ($0.record.agent == "crush", $0.dialog.own != nil) }
        let isFree = { self.state.withLock { !$0.isBehind } }
        if isCrush { return isFree() && crushTakes() }
        if isOpen { return false }
        guard let left, !isAtField(left) else { return isFree() }
        // Some draw elsewhere for a moment, and what was sent last has 3 s to begin a turn.
        let wait = max(1, 3 - Date().timeIntervalSince(left.since))
        look(atMost: wait) { _ in isAtField(left) || !state.withLock(\.isAtRest) }
        guard !isAtField(left), state.withLock(\.isAtRest) else { return isFree() }
        let shown = toCursor().suffix(8)
        pty.write(Data([0x1B]))
        if look({ _ in isAtField(left) }) { return isFree() }
        let rows = toCursor().suffix(8), isMenu = state.withLock { $0.menuOpen() }
        guard isMenu || rows != shown && rows.last?.contains(/^[\s│┃]*[❯›>*!]\s*$/) == false else { return true }
        state.withLock { state in
            state.dialog.own = left
            state.trail.add("a dialog of the agent's own is over its field: what was sent waits")
        }
        return false
    }

    /// The dialog that `fieldTakes` found, until the field is back.
    func ownDialog() -> AgentMenu? {
        guard let own = state.withLock(\.dialog.own) else { return nil }
        if !isAtField(own) { return .terminals(own.name) }
        state.withLock { $0.dialog.own = nil }
        return nil
    }

    /// Whether the cursor is in the agent's field, as far as that can be told.
    private func isAtField(_ left: LeftOpen) -> Bool {
        let (mark, isMenu) = state.withLock { ($0.dialog.mark, $0.menuOpen()) }
        if isMenu { return false }
        guard let mark else { return true }
        let rows = toCursor()
        return rows.isEmpty || Self.isField(rows, after: mark, isEmpty: left.overEmpty)
    }

    /// Whether the last of `rows`, where the cursor is, is one of the field: `mark` and nothing else in an empty one.
    /// ↑ leaves an old message there, and the mark stands before its first row.
    /// Limit: where the mark is part of a frame, a row of what is behind the dialog may begin like that too.
    static func isField(_ rows: [String], after mark: String, isEmpty: Bool) -> Bool {
        let rows = rows.reversed().map(signs)
        guard !mark.isEmpty, !isEmpty else { return rows.first == mark }
        for row in rows {
            if row.hasPrefix(mark) { return true }
            if row.allSatisfy({ "─━▔▁╭╮╰╯┌┐└┘│┃".contains($0) }) { return false }
        }
        return false
    }

    /// What stands in the agent's field before `text`, all of which is in `row`, the one the cursor is in. nil when
    /// more than that is there, such as a picture.
    static func mark(before text: String, in row: String) -> String? {
        let (row, text) = (signs(row), signs(text))
        guard !text.isEmpty, row.hasSuffix(text),
            !row.dropLast(text.count).contains(where: { $0.isLetter || $0.isNumber })
        else { return nil }
        return String(row.dropLast(text.count))
    }

    /// `row` without its spaces. An agent has another sign before its field in another mode: they count as one.
    private static func signs(_ row: String) -> String {
        String(row.compactMap { $0.isWhitespace ? nil : "❯›*!".contains($0) ? ">" : $0 })
    }
}
