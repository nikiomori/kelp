import Core
import Foundation

// fx's message, which stands two columns in with no mark before it, and what its lines and colours mean.

extension DrawnWords {
    /// It is what comes after the last step, note, prompt or end of a turn, which begin left of it or in a colour of
    /// their own and have a blank row under them. `ink` is the colour of the field's bar, and of code in a line.
    static func fx(_ screen: [DrawnRow], _ ink: inout String?) -> Part? {
        guard let bar = screen.lastIndex(where: { $0.text.hasPrefix("┃") }) else { return nil }
        ink = screen[bar].looks.first?.ink
        // A dialog has the field's place, under a line across the screen.
        let foot =
            screen[(bar + 1)...].firstIndex { $0.text.hasPrefix("───") }
            ?? (screen[...bar].lastIndex { !$0.text.hasPrefix("┃") } ?? -1) + 1
        var below: [DrawnRow] = []
        for row in screen[..<foot].reversed() {
            let isWords = row.text.hasPrefix("  ") && row[0..<2].pieces.allSatisfy { $0.look.ink == nil }
            if row.isBlank || isWords && !row.text.contains(answered.regex) {
                below.append(row)
            } else if row.text.first == "┋" || below.allSatisfy(\.isBlank) && row.text.first.map(" •".contains) == true
            {
                below = [DrawnRow()]   // how far it is, and what waits to be sent
            } else {
                while below.last?.isBlank == false { below.removeLast() }
                return Part(below.map { $0.dropping(2) }, begins: true)
            }
        }
        return Part(below.map { $0.dropping(2) }, begins: false)
    }
    /// A question of its own, over the answer it got. A list stands further in.
    private static let answered = HeldRegex(/^ {2}\d+\)\ /)

    /// The whole message by fx's lines and colours. A block of code stands between two lines, the first with its
    /// language, and numbers two columns further in than the words of what they are in.
    static func lined(_ rows: [DrawnRow], _ ink: String?) -> [DrawnRow] {
        var out = rows, isCode = false, items: [(words: Int, shift: Int)] = []
        for (index, row) in rows.enumerated() {
            let next = index + 1 < rows.count ? rows[index + 1] : nil
            if let line = row.text.wholeMatch(of: edge.regex), isCode || line.1 != nil || next?.isBlank == false {
                out[index].kind = .edge
                isCode.toggle()
                continue
            }
            guard !isCode else {
                out[index].kind = .code
                continue
            }
            guard !row.isBlank, !row.isLine else { continue }
            let blanks = row.blanks, mark = row.words.text.prefixMatch(of: point.regex)?.output
            let own = mark?.1 == nil ? 0 : 2
            items.removeAll { $0.words > blanks - own }
            let shift = min((items.last?.shift ?? 0) + own, blanks)
            if let mark { items.append((blanks + mark.0.count, shift)) }
            var row = row.dropping(shift)
            for at in row.pieces.indices { row.pieces[at].look.isCode = ink != nil && row.pieces[at].look.ink == ink }
            // A paragraph may begin with bold words: the next ones tell.
            if blanks == 0, index == 0 || rows[index - 1].isBlank, next?.isBlank != false, let level = level(row),
                level != 2 || next != nil
            {
                row.kind = .heading(level)
                for at in row.pieces.indices { row.pieces[at].look.isBold = false }
            }
            out[index] = row
        }
        return out
    }
    private static let edge = HeldRegex(/─+( \S+ ─+)?/), point = HeldRegex(/(?:(\d+[.)])|[•✓☐])\ +/)

    /// The level of a heading that looks like `row`: all of it has the heading's look, and a link in it a line more.
    private static func level(_ row: DrawnRow) -> Int? {
        let looks = row.looks, words = looks.filter { $0.link == nil }
        let isUnderlined = !words.isEmpty && words.allSatisfy(\.isUnderlined), isDim = looks.allSatisfy(\.isDim)
        guard looks.allSatisfy(\.isBold) else { return isUnderlined ? isDim ? 5 : 3 : nil }
        return isUnderlined ? 1 : isDim ? 4 : 2
    }
}
