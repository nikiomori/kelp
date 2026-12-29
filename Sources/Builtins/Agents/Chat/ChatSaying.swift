import Core
import Foundation

extension ChatModel {
    /// The agent's words as it shows them, message by message, until its file has them.
    var saying: [String] {
        let drawn = app.latest(ConversationEvent.self, id)?.drawn == true, turns = turns
        let said = Array(sayingAll.drop { drawn && past.contains($0) })
        // A slash command that prints starts no turn: what was said before it isn't new under it.
        let asked = turns.indices.last {
            turns[$0].role == .user && turns[$0].amid != true && turns[($0 + 1)...].first?.printed == nil
        }
        let turn = turns[(asked.map { $0 + 1 } ?? 0)...].filter { $0.role == .agent && $0.printed == nil }
        let written = turn.map(\.text).joined(separator: "\n\n")
        let known = drawn ? Self.drawn(said, in: written, over: !working) : Self.known(said, in: written)
        return Array(said.dropFirst(known))
    }

    /// All its words of the turn, and of one that is over until the next begins.
    var sayingAll: [String] {
        let event = app.latest(ConversationEvent.self, id)
        return ((event?.earlier ?? []) + [event?.saying ?? ""])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    // How many of the first messages the file has. One before the last it has is there as well, or was dropped, as a
    // lost connection does to a message. Each is looked for after the one before it: a new message may begin as an old
    // one did.

    /// A message cut to fit keeps its end, and one that was stopped has more in the file, so its last words are looked
    /// for. The space between them doesn't count: Claude Code shows the texts of one message without any.
    private static func known(_ said: [String], in written: String) -> Int {
        var written = unspaced(written)[...], known = 0
        for (index, text) in said.enumerated() {
            guard let found = written.range(of: unspaced(text).suffix(200), options: .literal) else { continue }
            (written, known) = (written[found.upperBound...], index + 1)
        }
        return known
    }

    private static func unspaced(_ text: String) -> String {
        String(decoding: text.utf8.filter { $0 > 32 }, as: UTF8.self)
    }

    /// Of messages read off a screen, which the file writes a little differently: by the letters they begin or end
    /// with. Once the turn is `over`, a file with as much to say has them all, and what the user stopped is only here.
    private static func drawn(_ said: [String], in written: String, over: Bool) -> Int {
        let said = said.map { letters($0.unicodeScalars) }, key = 40
        var written = letters(written.unicodeScalars.suffix(20_000))[...], known = 0
        for (index, text) in said.enumerated() {
            if let found = written.range(of: text.prefix(key), options: .literal) {
                written = Substring(written[found.lowerBound...].utf8.dropFirst(text.utf8.count))
            } else if let found = written.range(of: text.suffix(key), options: .literal) {
                written = written[found.upperBound...]
            } else {
                continue
            }
            known = index + 1
        }
        let left = said.dropFirst(known).map(\.utf8.count).reduce(0, +)
        return over && written.utf8.count * 10 >= left * 9 ? said.count : known
    }

    /// By scalars and bytes: by characters a long turn took 4 ms of the main thread each time.
    private static func letters(_ text: some Sequence<Unicode.Scalar>) -> String {
        var out: [UInt8] = []
        for scalar in text where scalar.isASCII ? isalnum(Int32(scalar.value)) != 0 : scalar.properties.isAlphabetic {
            out += scalar.utf8
        }
        return String(decoding: out, as: UTF8.self)
    }
}
