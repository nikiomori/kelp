import Core
import Foundation
import GhosttyVt

// `kelp terminal read --screen`: what a session's screen shows now, for a full-screen program (psql, htop, another
// agent) whose printed tail is only cursor moves. The app isn't asked: a hidden tab has no terminal to read.

/// A terminal without a window (libghostty-vt), for one read.
enum Screen {
    /// What the session's screen shows now: its history replayed into a terminal of its size, read back as text.
    /// Nothing is kept between reads.
    /// Limit: the history holds no resizes, so all of it is replayed at today's size.
    /// Limit: only the last `LiveSession.ringLimit` bytes are replayed; what a full-screen program drew before them and
    /// never drew again is missing.
    static func text(of id: String, in sessions: Sessions) throws -> String {
        if let ls = sessions.existing(id), let size = ls.pty.size {
            let history = ls.state.withLock { $0.historyModes.restore + $0.ring.suffix(LiveSession.ringLimit) }
            return try text(of: history, cols: size.cols, rows: size.rows)
        }
        // Limit: an ended session's size isn't kept: it's read at the size sessions start at.
        let start = Sessions.Launch(), log = try sessions.liveSessionOrLog(id, bytes: LiveSession.ringLimit)
        return try text(of: log, cols: start.cols, rows: start.rows)
    }

    /// What stands before the cursor on its row after `bytes`.
    static func beforeCursor(of bytes: Data, cols: UInt16, rows: UInt16) throws -> String {
        let mark = "\u{10FFFD}"   // printed there, to be found in the text
        let shown = try text(of: bytes + Data(mark.utf8), cols: cols, rows: rows)
        guard let at = shown.range(of: mark) else { return "" }
        return String(shown[..<at.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).last ?? "")
    }

    /// What a `cols`×`rows` terminal shows after `bytes`, as text: no scrollback, trailing spaces trimmed.
    static func text(of bytes: Data, cols: UInt16, rows: UInt16) throws -> String {
        var made: GhosttyTerminal?
        guard ghostty_terminal_new(nil, &made, max(cols, 1), max(rows, 1)) == GHOSTTY_SUCCESS, let terminal = made
        else {
            throw RPCError.internalError("Couldn't make a terminal to read the screen in.")
        }
        defer { ghostty_terminal_free(terminal) }
        var noScrollback = 0
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &noScrollback)
        bytes.withUnsafeBytes {
            ghostty_terminal_vt_write(terminal, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        var formatter: GhosttyFormatter?
        var out: UnsafeMutablePointer<UInt8>?, count = 0
        defer {
            if let out { ghostty_free(nil, out, count) }
            ghostty_formatter_free(formatter)
        }
        // A new formatter writes plain text with trailing spaces trimmed.
        guard ghostty_formatter_terminal_new(nil, &formatter, terminal) == GHOSTTY_SUCCESS,
            let formatter, ghostty_formatter_format_alloc(formatter, nil, &out, &count) == GHOSTTY_SUCCESS
        else { throw RPCError.internalError("Couldn't read the screen.") }
        return String(decoding: UnsafeBufferPointer(start: out, count: count), as: UTF8.self)
    }
}
