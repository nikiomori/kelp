import Core
import CryptoKit
import Foundation

// MARK: - A chat's menu on the phone, and its terminal

extension PhoneBridge {
    /// The keys a phone's keyboard lacks, as a terminal sends them.
    /// Limit: an arrow is sent as in the terminal's normal mode; a program that takes only application-mode arrows
    /// (`ESC O A`) misses it.
    static let keys = ["esc": "\u{1B}", "tab": "\t", "up": "\u{1B}[A", "down": "\u{1B}[B", "enter": "\r"]

    /// What the chat's terminal shows now, as text, with a `seen` to send with the next read: while the screen stays as
    /// it is, the answer is `same` alone.
    func screen(_ sent: JSONValue?, of session: Session) async throws -> Reply {
        let text = try await call(SessionRead(id: session.id, screen: true))
        let seen = Data(SHA256.hash(data: Data(text.utf8)).prefix(9)).base64URL
        guard sent?["seen"]?.string != seen else { return Reply(status: 200, body: .object(["same": .bool(true)])) }
        return Reply(status: 200, body: .object(["text": .string(text), "seen": .string(seen)]))
    }

    /// Types one of `keys` into the chat's terminal, as the user's own keystroke.
    func key(_ sent: JSONValue?, to session: Session) async throws -> Reply {
        guard let typed = sent?["key"]?.string.flatMap({ Self.keys[$0] }) else { return .failed(400, "No such key.") }
        _ = try await call(SessionWrite(id: session.id, base64: Data(typed.utf8).base64EncodedString()))
        return Reply(status: 204)
    }

    /// Renames the chat; with no name it is named from its task again, as on the Mac.
    func rename(_ sent: JSONValue?, _ session: Session) async throws -> Reply {
        guard let title = sent?["title"]?.string else { return .failed(400, "Send {\"title\"}.") }
        _ = try await call(SessionRename(id: session.id, title: String(title.prefix(200))))
        return Reply(status: 204)
    }
}
