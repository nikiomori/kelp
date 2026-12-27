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
    /// The keys for a message the user wrote (`wrote`), once. nil for any other text. A message that starts as a
    /// command or a mode of the agent's does stays in one paste, where it is text.
    mutating func body(ofOwn text: String) -> String? {
        func bare(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let index = kept.ownWords.firstIndex(where: { bare($0.text) == bare(text) }) else { return nil }
        let own = kept.ownWords.remove(at: index)
        guard let first = bare(text).first, !"/!#&".contains(first) else { return nil }
        return LiveSession.body(text, pasted: own.pasted)
    }
}
