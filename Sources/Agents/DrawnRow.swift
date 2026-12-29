import Foundation

/// A row of a terminal's screen, as pieces of text that look the same.
public struct DrawnRow: Equatable, Sendable {
    public struct Look: Equatable, Sendable {
        public var isBold = false, isDim = false, isItalic = false, isUnderlined = false
        /// Its colour and the one behind it as the program gave them ("2;166;227;161", "5;12"), and nil for the
        /// terminal's own. `link` is the address it leads to.
        public var ink: String?, ground: String?, link: String?
        /// It names something in code. An agent has colours of its own for that (`DrawnWords`).
        public var isCode = false
    }
    public struct Piece: Equatable, Sendable {
        public var text: String, look = Look()
    }
    /// What a row of a message is, once its agent's colours are read. `edge`: a line around code.
    public enum Kind: Equatable, Sendable { case words, code, edge, table, heading(Int) }
    public var pieces: [Piece] = [], kind = Kind.words

    public var text: String { pieces.map(\.text).joined() }
    public var isBlank: Bool { pieces.allSatisfy { $0.text.allSatisfy { $0 == " " } } }
    /// Its words without what an agent draws around them, to find them again elsewhere.
    public var letters: String { text.filter { $0.isLetter || $0.isNumber } }

    /// The rows of a screen that libghostty wrote down with its styles (`Screen.Terminal`): each style comes whole,
    /// after a reset, and blanks without one as a move of the cursor.
    public static func rows(of screen: String) -> [DrawnRow] {
        let bytes = Array(screen.utf8)
        var rows = [DrawnRow()], look = Look(), at = 0, from = 0
        func take() { rows[rows.count - 1].add(String(decoding: bytes[from..<at], as: UTF8.self), look) }
        while at < bytes.count {
            guard bytes[at] < 0x20 else {
                at += 1
                continue
            }
            take()
            switch bytes[at] {
            case 0x0A: rows.append(DrawnRow())
            case 0x1B where bytes[at...].dropFirst().first == UInt8(ascii: "["):
                let end = bytes[(at + 2)...].firstIndex { $0 >= 0x40 } ?? bytes.count - 1
                let codes = String(decoding: bytes[(at + 2)..<max(at + 2, end)], as: UTF8.self)
                switch bytes[end] {
                case UInt8(ascii: "m"): look.set(codes)
                case UInt8(ascii: "C"): rows[rows.count - 1].add(String(repeating: " ", count: Int(codes) ?? 1), Look())
                default: break   // cells that were cleared
                }
                at = end
            case 0x1B:   // ESC ] 8 ; how ; address ESC \
                let end = bytes[(at + 1)...].firstIndex(of: 0x1B) ?? bytes.count - 1
                let said = String(decoding: bytes[at..<end], as: UTF8.self).split(
                    separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
                look.link = said.count == 3 && !said[2].isEmpty ? String(said[2]) : nil
                at = min(end + 1, bytes.count - 1)
            default: break
            }
            at += 1
            from = at
        }
        take()
        return rows
    }

    /// The part of its characters in `range`.
    public subscript(range: Range<Int>) -> DrawnRow {
        var row = self, at = 0
        row.pieces = pieces.compactMap { piece in
            let count = piece.text.count, from = max(range.lowerBound - at, 0), to = min(range.upperBound - at, count)
            at += count
            return from < to ? Piece(text: String(piece.text.dropFirst(from).prefix(to - from)), look: piece.look) : nil
        }
        return row
    }
    public func dropping(_ count: Int) -> DrawnRow { self[count..<Int.max] }
    /// Without the blanks at its end, and without them at its start as well.
    public var trimmed: DrawnRow {
        let text = text
        return self[0..<text.count - text.reversed().prefix { $0 == " " }.count]
    }
    public var words: DrawnRow { trimmed.dropping(blanks) }
    /// How many blanks it begins with.
    var blanks: Int { text.prefix { $0 == " " }.count }

    private mutating func add(_ text: String, _ look: Look) {
        guard !text.isEmpty else { return }
        if pieces.last?.look == look {
            pieces[pieces.count - 1].text += text
        } else {
            pieces.append(.init(text: text, look: look))
        }
    }
}

extension DrawnRow.Look {
    /// "1", "38;2;166;227;161": one code of a style.
    fileprivate mutating func set(_ codes: String) {
        let parts = codes.split(separator: ";", maxSplits: 1).map(String.init)
        switch parts.first {
        case nil, "0": self = Self(link: link)
        case "1": isBold = true
        case "2": isDim = true
        case "3": isItalic = true
        case "4": isUnderlined = true
        case "38": ink = parts.last
        case "48": ground = parts.last
        default: break
        }
    }
}
