import Core
import Foundation

// A password prompt in the terminal (`Session.passwordPrompt`): the app types into it in Secure Keyboard Entry.

extension LiveSession {
    /// Follows the prompt after a chunk of output: it is up once the output stops mid-line, as a prompt waits, while
    /// the terminal reads a password (`PTY.readsPassword`), and down once it doesn't (⌃C, or the program went on).
    /// Sending the line takes it down too (`userInput`), and what the program prints next ends its line ("\n" after
    /// the password), so the lock doesn't come back before echo does. Runs on the PTY's queue, off the state's lock:
    /// the terminal is read under the PTY's own.
    /// Limit: a program that turns echo off and keeps printing a line it rewrites (a progress bar) puts the lock up.
    func notePassword(_ chunk: Data) {
        let up = state.withLock { $0.record.passwordPrompt == true }
        guard up || Self.waitsMidLine(chunk) else { return }
        let hidden = pty.hidesTyping
        guard hidden != up else { return }
        state.withLock { st in
            st.record.passwordPrompt = hidden ? true : nil
            emit(st.record)
        }
    }

    /// Whether a chunk of output stops mid-line, as a prompt does: anything but a line's end last.
    static func waitsMidLine(_ chunk: Data) -> Bool {
        guard let last = chunk.last else { return false }
        return last != 0x0A && last != 0x0D
    }
}
