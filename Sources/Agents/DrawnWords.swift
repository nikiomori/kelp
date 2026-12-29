import Core
import Foundation

/// The messages an agent writes, read off its screen as it draws them: for one whose conversation has a message only
/// once it is finished. Its steps, what it thinks, its notes and the messages that wait to be sent aren't among them.
public struct DrawnWords: Sendable {
    /// The agents whose screens it reads.
    public static let agents: Set<String> = [Session.codexAgent, "grok", "copilot", "fx", "hermes", "muse"]
    /// The most messages kept: the conversation has those before them.
    private static let most = 8

    private let agent: String
    /// The message that was there before: it isn't one of these.
    private var old = ""
    /// The colour of Muse's or Hermes' words, as the last message began, or of what fx marks as code.
    private var ink: String?
    /// `columns`: the fewest the window had meanwhile, for rows that scrolled away stay broken where they were.
    /// `grown`: the rows that were seen growing. Codex draws one of code only once it is whole.
    private var messages: [(rows: [DrawnRow], text: String, columns: Int, grown: Set<Int>)] = []

    /// `before`: what the screen showed, `columns` wide, before the first of the messages.
    public init(_ agent: String, after before: String = "", columns: Int = 0) {
        self.agent = agent
        read(before, columns: columns)
        (old, messages) = (Self.letters(messages.last?.rows ?? []), [])
    }

    /// The messages as Markdown, oldest first.
    public var texts: [String] { messages.map(\.text) }

    /// Reads the screen as it is drawn now, `columns` wide (`DrawnRow.rows`).
    public mutating func read(_ screen: String, columns: Int) {
        let screen = DrawnRow.rows(of: screen).map(\.trimmed)
        let part: Part? =
            switch agent {
            case "grok": Self.grok(screen)
            case "copilot": Self.copilot(screen)
            case "fx": Self.fx(screen, &ink)
            case "hermes": Self.hermes(screen, &ink)
            case "muse": Self.muse(screen, &ink)
            default: Self.codex(screen)
            }
        guard let part, !part.rows.isEmpty else { return }
        var rows = part.rows
        if !part.begins {
            guard let last = messages.last, let whole = Self.joined(last.rows, rows) else { return }   // unseen before
            rows = whole
        }
        let known = Self.letters(messages.last?.rows ?? []), seen = Self.letters(rows)
        // Fewer of the same: it is just being drawn anew, or the next one begins alike.
        if seen.count < known.count && known.hasPrefix(seen) { return }
        if part.begins {
            if seen == old { return }
            let goesOn =
                seen.hasPrefix(known) || seen.count * 2 >= known.count && known.hasPrefix(seen.prefix(Self.key))
            if messages.isEmpty || !goesOn {
                // One from before is the last in sight while Muse draws its screen anew.
                let before = [old] + messages.dropLast().map { Self.letters($0.rows) }
                guard !before.contains(where: { $0.hasPrefix(seen) }) else { return }
                messages = messages.suffix(Self.most - 1) + [([], "", columns, [])]
            }
        }
        let last = messages[messages.count - 1]
        guard rows != last.rows else { return }   // only what stands around it moved
        var grown = columns == last.columns ? last.grown : []   // the rows are others in another width
        if let end = last.rows.indices.last, end < rows.count, rows[end].text != last.rows[end].text,
            rows[end].text.hasPrefix(last.rows[end].text)
        {
            grown.insert(end)
        }
        let columns = min(last.columns, columns)
        let told =
            switch agent {
            case Session.codexAgent: Self.told(rows, columns: columns - 2, grown: grown)
            case "fx": Self.lined(rows, ink)
            case "hermes": Self.unmarked(rows)
            case "muse": Self.marked(rows, ink)
            default: rows
            }
        messages[messages.count - 1] = (rows, Self.markdown(told), columns, grown)
    }

    /// What of the last message is on the screen, without the margin and what stands beside it.
    struct Part {
        var rows: [DrawnRow]
        /// Whether its first row is the message's. The rows before it scrolled away otherwise.
        var begins: Bool

        /// `below`: its rows from the last one up.
        init(_ below: [DrawnRow], begins: Bool) {
            rows = Array(below.drop(while: \.isBlank).reversed().drop(while: \.isBlank))
            self.begins = begins
        }
    }
}

// The rows that scrolled away are kept.
extension DrawnWords {
    /// The rows of `old` that scrolled away, and those that are `seen` now. They meet by their letters: a window of
    /// another width breaks the rows elsewhere. nil when they don't meet.
    private static func joined(_ old: [DrawnRow], _ seen: [DrawnRow]) -> [DrawnRow]? {
        let all = letters(old), words = seen.indices.filter { !seen[$0].letters.isEmpty }
        func meet(at index: Int, _ least: Int) -> [DrawnRow]? {
            let start = letters(seen[index...]).prefix(key)
            guard start.count >= least, let at = all.range(of: start, options: [.backwards, .literal])?.lowerBound
            else { return nil }
            return join(old, all.distance(from: all.startIndex, to: at), seen[index...])
        }
        if let rows = meetInTable(old, seen) ?? words.first.flatMap({ meet(at: $0, few) }) { return rows }
        if let rows = words.lazy.compactMap({ meet(at: $0, key) }).first { return rows }
        // Only the end of its last row was seen before, with the lines and blank rows above it.
        let rest = letters(seen)
        for count in stride(from: min(key, all.count), through: few, by: -1) where rest.hasPrefix(all.suffix(count)) {
            return join(old, all.count - count, seen.drop { $0.letters.isEmpty })
        }
        return nil
    }

    /// A table is drawn anew as it grows, with its cells broken elsewhere. The first of its rows that is whole is found
    /// by how each cell begins, and by what comes after it, which only grows: another table may have the same row.
    private static func meetInTable(_ old: [DrawnRow], _ seen: [DrawnRow]) -> [DrawnRow]? {
        func known(_ rows: [DrawnRow]) -> [(at: Int, cells: [String])] {
            cells(rows[...]).filter { $0.at > 0 && "├─━".contains(rows[$0.at - 1].text.first ?? " ") }
                .map { ($0.at, $0.cells.map(letters)) }
        }
        lazy var before = known(old)
        for row in known(seen) {
            let same = before.last {
                $0.cells.count == row.cells.count && $0.cells.joined().count >= few
                    && zip($0.cells, row.cells).allSatisfy { $1.hasPrefix($0) }
                    && letters(old[$0.at...]).count * 4 <= letters(seen[row.at...]).count * 5
            }
            if let same { return Array(old[..<same.at]) + seen[row.at...] }
        }
        return nil
    }

    /// The first `letters` letters of `old`, with the lines and blank rows after them, then `seen`. A row that `seen`
    /// begins within was broken elsewhere before, and goes on in it.
    private static func join(_ old: [DrawnRow], _ letters: Int, _ seen: ArraySlice<DrawnRow>) -> [DrawnRow] {
        var left = letters, out: [DrawnRow] = []
        for row in old {
            let count = row.letters.count
            guard count > left else {
                out.append(row)
                left -= count
                continue
            }
            guard left > 0, let first = seen.first?.words else { break }
            let places = row.text.enumerated().filter { $0.element.isLetter || $0.element.isNumber }.map(\.offset)
            var part = row[0..<places[left]]
            let mark = first.text.prefix { !$0.isLetter && !$0.isNumber }   // it is in both
            if part.text.hasSuffix(mark) { part = part[0..<part.text.count - mark.count] }
            part.pieces += first.pieces
            return out + [part] + seen.dropFirst()
        }
        return out + seen
    }

    /// So many letters tell a place in a message, and so few still do at its end.
    private static let key = 40, few = 8
    private static func letters(_ rows: some Sequence<DrawnRow>) -> String { rows.map(\.letters).joined() }
}
