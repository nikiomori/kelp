import Core
import Foundation

/// Claude Code folds a paste of four lines or more, or of over 800 characters, and tells the model that the user may
/// not have written it. So the user's own words go in pieces under that, and what they pasted, or what goes with the
/// message, in one paste each.
extension LiveSession {
    /// Notes that the user wrote `text`, all but `pasted`, for when it is typed.
    func wrote(_ text: String, pasted: [String]) {
        state.withLock { $0.kept.ownWords = $0.kept.ownWords.suffix(9) + [.init(text: text, pasted: pasted)] }
    }

    static func pasted(_ text: String) -> String { "\u{1B}[200~" + text + "\u{1B}[201~" }

    /// Lines, each with its newline, none longer than a paste that stays words.
    static func pieces(_ text: String) -> [String] {
        var pieces: [String] = [], piece = ""
        for character in text {
            piece.append(character)
            if character == "\n" || piece.utf16.count >= 600 {
                pieces.append(piece)
                piece = ""
            }
        }
        return piece.isEmpty ? pieces : pieces + [piece]
    }

    static func body(_ text: String, pasted: [String]) -> String {
        var body = "", rest = text[...]
        while let next = pasted.filter({ !$0.isEmpty }).compactMap({ rest.range(of: $0) }).min(by: {
            ($0.lowerBound, $1.upperBound) < ($1.lowerBound, $0.upperBound)
        }) {
            body += pieces(typeable(String(rest[..<next.lowerBound]))).map(Self.pasted).joined()
            body += Self.pasted(typeable(String(rest[next])))
            rest = rest[next.upperBound...]
        }
        return body + pieces(typeable(String(rest))).map(Self.pasted).joined()
    }
}

extension LiveSession.State {
    /// What in `text` isn't the user's own words (`wrote`), once. nil for a text they didn't write.
    mutating func notOwn(in text: String) -> [String]? {
        func bare(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let index = kept.ownWords.firstIndex(where: { bare($0.text) == bare(text) }) else { return nil }
        return kept.ownWords.remove(at: index).pasted
    }
}

extension LiveSession {
    /// The keys for `text`. Words to an agent (`isSaid`) are a paste: a question that opens just then reads keys as its
    /// answer (Codex a "y", Copilot and Qwen Code a "1", Crush an "s"), and lets a paste go by. A message of the user's
    /// that starts as a command or a mode of the agent's does stays in one paste, where it is text. Nothing is no keys:
    /// Claude Code takes an empty paste for a picture on the clipboard. The ten agents tried give their model all of a
    /// paste; a long line shows as "[Pasted ~1 lines]" in OpenCode (150 characters) and Kilo (800).
    /// Limit: Cursor Agent, Droid and Antigravity need an account and weren't tried. One line that is such a command
    /// needs keys, and a question can still open as the agent reads them.
    static func keys(_ text: String, notOwn: [String]?, paste: Bool, isSaid: Bool) -> String {
        guard let first = text.first else { return "" }
        let isWords = !"/!#&".contains(first)
        if let notOwn, isWords { return body(text, pasted: notOwn) }
        return paste || isSaid && isWords || text.contains("\n") ? pasted(text) : text
    }
}
