import Foundation

/// A place in an answer: one of its texts that can be selected, and how far into it, in UTF-16 units.
struct ChatTextSpot: Comparable {
    var text: Int, offset: Int
    static func < (left: Self, right: Self) -> Bool { (left.text, left.offset) < (right.text, right.offset) }
}

extension ChatMarkdown {
    /// The texts of `blocks` that can be selected, from top to bottom. `shown` says which pictures are drawn, by
    /// their paths, and which diagrams and formulas, by their source; the others are words.
    /// Limit: a formula drawn among words counts as its source, so a selection that starts or ends after one in its
    /// text is off by what the source is longer.
    static func texts(_ blocks: [Block], shown: (String) -> Bool) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .text(let text, _), .item(let text, _, _): [String(text.characters)]
            case .picture(let text, let path, _, _): shown(path) ? [] : [String(text.characters)]
            case .quote(let blocks, _): texts(blocks, shown: shown)
            case .code(let text, _): shown(text) ? [] : [text]
            case .rule: []
            case .table(let rows): rows.joined().map { String($0.characters) }
            }
        }
    }

    /// What is between two places of an answer as plain text: its lists keep their marks, a table's cells are tabs
    /// apart.
    static func plain(_ blocks: [Block], from start: ChatTextSpot, to end: ChatTextSpot, shown: (String) -> Bool)
        -> String
    {
        var next = 0
        return plain(blocks, &next, start, end, shown) ?? ""
    }

    private static func plain(
        _ blocks: [Block], _ next: inout Int, _ start: ChatTextSpot, _ end: ChatTextSpot, _ shown: (String) -> Bool
    ) -> String? {
        /// The part of the next text that is between the two.
        func cut(_ text: String, _ next: inout Int) -> String? {
            defer { next += 1 }
            guard next >= start.text, next <= end.text else { return nil }
            let units = text.utf16.count
            let from = next == start.text ? min(start.offset, units) : 0
            let to = next == end.text ? min(end.offset, units) : units
            return from < to ? (text as NSString).substring(with: NSRange(from..<to)) : nil
        }
        var all = "", before: Block?
        for block in blocks {
            let first = next == start.text && start.offset > 0   // taken from its middle, so without its mark
            let part: String? =
                switch block {
                case .text(let text, _): cut(String(text.characters), &next)
                case .item(let text, let mark, let depth):
                    cut(String(text.characters), &next).map { first ? $0 : listed($0, mark, depth) }
                case .picture(let text, let path, let mark, let depth):
                    shown(path)
                        ? nil : cut(String(text.characters), &next).map { depth == 0 ? $0 : listed($0, mark, depth) }
                case .quote(let blocks, _): plain(blocks, &next, start, end, shown)
                case .code(let text, let language):
                    if shown(text) {
                        next > start.text && next <= end.text ? fenced(text, language) : nil
                    } else {
                        cut(text, &next)
                    }
                case .rule: nil
                case .table(let rows):
                    rows.compactMap { row in
                        let cells = row.compactMap { cut(String($0.characters), &next) }
                        return cells.isEmpty ? nil : cells.joined(separator: "\t")
                    }.joined(separator: "\n").nonEmpty
                }
            guard let part else { continue }
            if let before { all += goesOn(before, block) ? "\n" : "\n\n" }
            all += part
            before = block
        }
        return all.nonEmpty
    }

    private static func listed(_ text: String, _ mark: String?, _ depth: Int) -> String {
        String(repeating: "    ", count: max(0, depth - 1)) + (mark.map { $0 + " " } ?? "  ") + text
    }
}

extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}
