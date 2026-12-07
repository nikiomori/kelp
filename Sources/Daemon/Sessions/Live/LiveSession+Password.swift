import Core
import Foundation

// A password prompt in the terminal (`Session.passwordPrompt`): the app types into it in Secure Keyboard Entry.

extension LiveSession {
    /// Follows the prompt after a chunk of output: it is up once the output ends asking for a secret while the terminal
    /// reads a line without echoing it, and down once the terminal echoes again (⌃C, or the program went on). Sending
    /// the line takes it down too (`userInput`). Runs on the PTY's queue, off the state's lock: the terminal is read
    /// under the PTY's own.
    func notePassword(_ chunk: Data) {
        let up = state.withLock { $0.record.passwordPrompt == true }
        guard up || Self.asksSecret(chunk) else { return }
        let hidden = pty.hidesTyping
        guard hidden != up else { return }
        state.withLock { st in
            st.record.passwordPrompt = hidden ? true : nil
            emit(st.record)
        }
    }

    /// Whether a chunk of output ends asking for a secret ("Password:", "Enter passphrase for key …:"). A prompt is the
    /// last thing a program prints before it waits, so only the chunk's end is read, in lower case.
    /// Limit: a prompt in another language, or one printed before its program turns echo off, isn't seen.
    static func asksSecret(_ chunk: Data) -> Bool {
        let tail = Data(chunk.suffix(160).map { $0 | 0x20 })   // A–Z to a–z; no other byte becomes a letter
        return secretWords.contains { tail.range(of: $0) != nil }
    }
    private static let secretWords = ["password", "passphrase", "pass phrase"].map { Data($0.utf8) }
}
