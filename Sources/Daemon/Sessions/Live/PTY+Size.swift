import Foundation

/// The terminal's size, and what is written to a program that may not have noticed a new one.
extension PTY {
    /// When, by the uptime, the program last printed something, its terminal last got another size (nil once the
    /// program has noticed), and something was last written to it.
    struct Times { var printed = 0.0, resized: TimeInterval?, written = 0.0 }
    static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// A program can lose what's written to it while a resize waits for it too: Grok's event loop (crossterm's) takes
    /// one of the two and hears of the other only with the next key. `kelp attach` sends the terminal's size with the
    /// first output, while Grok still starts, so the answers to its questions, there before it looked, lay unread until
    /// the user's first message and became the start of it, and Grok never reported its state. So what's written waits
    /// until this long after a resize. An answer waits until the program has been quiet for this long, unless it has
    /// read something written since the resize: Grok asks, draws and looks at its input within 10 ms. It waits twice as
    /// long at most, for a program that prints all along: Qwen Code gives up on an answer between 110 and 260 ms.
    /// Limit: a program that gets no turn for longer than this can still lose it.
    static let toNotice: TimeInterval = 0.05

    /// Gives the terminal a size. The size it has already is no resize: the program isn't told of it.
    func resize(cols: UInt16, rows: UInt16) {
        phase.withLock {
            var size = winsize(ws_row: rows, ws_col: cols, ws_xpixel: 0, ws_ypixel: 0), old = winsize()
            guard $0.open, ioctl(primaryFD, TIOCGWINSZ, &old) == 0, (old.ws_col, old.ws_row) != (cols, rows) else {
                return
            }
            times.withLock { $0.resized = Self.uptime }
            _ = ioctl(primaryFD, TIOCSWINSZ, &size)
        }
    }

    /// Waits, on the queue of what's written, as `toNotice` says. A resize that comes meanwhile is waited for as well.
    func waitForResizeToBeNoticed(answering: Bool) {
        let began = Self.uptime
        while case let now = times.withLock({ $0 }), let resized = now.resized {
            let since = answering ? min(max(resized, now.printed), max(resized, began) + Self.toNotice) : resized
            let left = since + Self.toNotice - Self.uptime
            if now.written > resized, unread == 0 {   // it has read something since, so it looked
                times.withLock { if $0.resized == resized { $0.resized = nil } }
            } else if left > 0 {
                Thread.sleep(forTimeInterval: left)
            } else {
                return
            }
        }
    }

    /// Waits until what was given to `write` before went in, which `toNotice` can hold up. The time between keys that
    /// mean something else at once counts from then.
    func waitForWrites() {
        let gone = DispatchSemaphore(value: 0)
        writes.async { gone.signal() }
        _ = gone.wait(timeout: .now() + 4 * Self.toNotice)
    }

    /// How many bytes written to the program it hasn't read yet.
    private var unread: Int32 {
        phase.withLock {
            var count: Int32 = 0
            if $0.open { _ = ioctl(primaryFD, 0x4004_667F, &count) }   // FIONREAD, a macro Swift doesn't see
            return count
        }
    }

    /// Its size now; nil once closed.
    var size: (cols: UInt16, rows: UInt16)? {
        phase.withLock {
            var ws = winsize()
            guard $0.open, ioctl(primaryFD, TIOCGWINSZ, &ws) == 0 else { return nil }
            return (ws.ws_col, ws.ws_row)
        }
    }
}
