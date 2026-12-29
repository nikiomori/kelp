import Core
import Foundation
import GhosttyVt

// `kelp terminal read --screen`: what a session's screen shows now, for a full-screen program (psql, htop, another
// agent) whose printed tail is only cursor moves. The app isn't asked: a hidden tab has no terminal to read.

/// A terminal without a window (libghostty-vt).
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

    /// The rows down to the cursor after `bytes`, of the last what stands before it.
    static func toCursor(of bytes: Data, cols: UInt16, rows: UInt16) throws -> [String] {
        let mark = "\u{10FFFD}"   // printed there, to be found in the text
        let shown = try text(of: bytes + Data(mark.utf8), cols: cols, rows: rows)
        guard let at = shown.range(of: mark) else { return [] }
        return shown[..<at.lowerBound].split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// What a `cols`×`rows` terminal shows after `bytes`, as text: no scrollback, trailing spaces trimmed.
    static func text(of bytes: Data, cols: UInt16, rows: UInt16) throws -> String {
        let terminal = try Terminal(cols: cols, rows: rows)
        terminal.write(bytes)
        return try terminal.text()
    }

    /// The terminal itself, for a screen that is read again as more is drawn on it.
    final class Terminal {
        private let terminal: GhosttyTerminal, formatter: GhosttyFormatter

        /// `styled`: its text has the codes of its styles (`DrawnRow.rows`). `joins`: a line that it broke itself, at
        /// its edge, is one row of the text.
        init(cols: UInt16, rows: UInt16, styled: Bool = false, joins: Bool = false) throws {
            var made: GhosttyTerminal?, writes: GhosttyFormatter?
            guard ghostty_terminal_new(nil, &made, max(cols, 1), max(rows, 1)) == GHOSTTY_SUCCESS, let made else {
                throw RPCError.internalError("Couldn't make a terminal to read the screen in.")
            }
            // A new formatter writes plain text with trailing spaces trimmed.
            guard ghostty_formatter_terminal_new(nil, &writes, made) == GHOSTTY_SUCCESS, let writes else {
                ghostty_terminal_free(made)
                throw RPCError.internalError("Couldn't read the screen.")
            }
            (terminal, formatter) = (made, writes)
            var noScrollback = 0
            _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &noScrollback)
            guard styled else { return }
            var emit = GHOSTTY_FORMATTER_FORMAT_VT, extras: GhosttyFormatterExtras = 0, joins = joins
            _ = ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &joins)
            _ = ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EMIT, &emit)
            _ = ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EXTRAS, &extras)
        }

        deinit {
            ghostty_formatter_free(formatter)
            ghostty_terminal_free(terminal)
        }

        func write(_ bytes: Data) {
            bytes.withUnsafeBytes {
                ghostty_terminal_vt_write(terminal, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
            }
        }

        func resize(cols: UInt16, rows: UInt16) {
            _ = ghostty_terminal_resize(terminal, max(cols, 1), max(rows, 1), 0, 0)
        }

        func text() throws -> String {
            var out: UnsafeMutablePointer<UInt8>?, count = 0
            defer { if let out { ghostty_free(nil, out, count) } }
            guard ghostty_formatter_format_alloc(formatter, nil, &out, &count) == GHOSTTY_SUCCESS else {
                throw RPCError.internalError("Couldn't read the screen.")
            }
            return String(decoding: UnsafeBufferPointer(start: out, count: count), as: UTF8.self)
        }
    }
}
