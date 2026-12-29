import Foundation

/// The words an agent shows while it writes them, message by message, for whoever reads its chat before the
/// conversation's file has them.
public enum SaidWords {
    /// Those of `said`, a turn's messages from the oldest on, that aren't in `written`, which is what the file has of
    /// the turn's words. `drawn`: they were read off a screen. `over`: the turn is.
    public static func left(of said: [String], in written: String, drawn: Bool, over: Bool) -> [String] {
        Array(said.dropFirst(drawn ? Self.drawn(said, in: written, over: over) : known(said, in: written)))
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

    /// Text that is still written, without the marks at its end that aren't whole yet: bold words and code look so from
    /// their first letter on, a link is its words, and an item or a table comes with its first words.
    public static func closed(_ text: String) -> String {
        guard fences(text).isMultiple(of: 2) else { return text }   // it is code
        let start = text.range(of: "\n\n", options: .backwards)?.upperBound ?? text.startIndex
        var last = String(text[start...])
        // A table is one only with the line under its head.
        if let head = last.hasPrefix("|") ? last.startIndex : last.range(of: "\n|")?.lowerBound,
            last[head...].dropFirst().count(where: { $0 == "\n" }) < 2
        {
            last.removeSubrange(head...)
        }
        if let at = last[(last.lastIndex(of: "\n") ?? last.startIndex)...].lastIndex(of: "["),
            unclosed(Array(last[..<at].utf8)).first != "`",
            let link = last[at...].wholeMatch(of: /\[([^\]]*)(\](\([^)]*)?)?/)
        {
            let words = String(link.1)
            last.removeSubrange(at...)
            if last.hasSuffix("!") { last.removeLast() } else { last += words }
        }
        for mark in unclosed(Array(last.utf8)) {
            while last.last?.isWhitespace == true { last.removeLast() }
            if last.hasSuffix(mark) { last.removeLast(mark.count) } else { last += mark }
        }
        // Nothing yet but what a line begins with. Under words, the dash of a list would make a heading of them.
        let line = last.lastIndex(of: "\n") ?? last.startIndex
        if last.utf8.distance(from: line, to: last.endIndex) < 16,
            last[line...].wholeMatch(of: /\s*([-+*=|`~]+|#+|\d+[.)]?)? *\[?[ xX]?\]? */) != nil
        {
            last.removeSubrange(line...)
        }
        return text[..<start] + last
    }

    /// The paragraphs of a text, which are whole once another begins. A block of code is one, blank lines and all, and
    /// so is a list's item with what is indented under it.
    public static func paragraphs(_ text: String) -> [String] {
        var all: [String] = [], isCode = false
        for part in text.components(separatedBy: "\n\n") {
            if let last = all.indices.last, isCode || part.first?.isWhitespace != false {
                all[last] += "\n\n" + part
            } else {
                all.append(part)
            }
            if !fences(part).isMultiple(of: 2) { isCode.toggle() }
        }
        return all
    }

    /// How many lines of `text` begin or end a block of code.
    private static func fences(_ text: String) -> Int {
        text.utf8.split(separator: UInt8(ascii: "\n")).count {
            let start = $0.drop { $0 == UInt8(ascii: " ") }.prefix(3)
            return start.elementsEqual("```".utf8) || start.elementsEqual("~~~".utf8)
        }
    }

    /// The marks that `text` opens and doesn't close, the inner ones first.
    private static func unclosed(_ text: [UInt8]) -> [String] {
        var isCode = false, one = false, two = false, at = 0
        func isBlank(_ at: Int) -> Bool { at < 0 || at < text.count && " \n".utf8.contains(text[at]) }
        while at < text.count {
            switch text[at] {
            case UInt8(ascii: "\\"): at += 1
            case UInt8(ascii: "`"): isCode.toggle()
            case UInt8(ascii: "*") where !isCode:
                if at + 1 < text.count, text[at + 1] == text[at] {
                    two.toggle()
                    at += 1
                } else if !isBlank(at - 1) || !isBlank(at + 1) {   // else a list's, or one between two words
                    one.toggle()
                }
            default: break
            }
            at += 1
        }
        return [(isCode, "`"), (one, "*"), (two, "**")].filter(\.0).map(\.1)
    }
}
