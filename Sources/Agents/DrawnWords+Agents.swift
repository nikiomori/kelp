import Core
import Foundation

// Where each agent's message stands on its screen, and what its colours mean.

// MARK: Codex

extension DrawnWords {
    /// Codex's: two columns in, its first row with a faint dot before it. Its status has a bright one, and a step
    /// stands further in.
    static func codex(_ screen: [DrawnRow]) -> Part? {
        // While it asks, its field is away. The last row that begins like it is an answer then, or what was said last.
        guard let field = screen.lastIndex(where: { $0.text.hasPrefix("›") }),
            !screen[field...].contains(where: { $0.text.contains(asks.regex) })
        else { return nil }
        var below: [DrawnRow] = []
        for row in screen[..<field].reversed() {
            switch row.text.first {
            case nil: below.append(row)
            case " " where row.text.hasPrefix("  └") && row.looks.first?.isDim == true: below = []   // a tip of its own
            case " ":
                if row.text.hasPrefix("    ▸") { return nil }
                // "Worked for 14s" is faint, and so are the lines of a table.
                if row.letters.isEmpty || !row.looks.allSatisfy(\.isDim) { below.append(row.dropping(2)) }
            case "•" where row.looks.first?.isDim == true && !row.text.contains(waits.regex):
                // A step's first word is bold, without the colour that has in a message. A plan's title is, too.
                if row.looks.dropFirst().first.map({ $0.isBold && $0.ink == nil }) == true {
                    return row.text == "• Proposed Plan" ? Part(below, begins: true) : nil
                }
                // A note of its own: some by their words, the rest say more in grey after them.
                guard !row.text.contains(note.regex), row.looks.last?.ink != "5;8" else { return nil }
                return Part(below + [row.dropping(2)], begins: true)
            case "•", "─": below = []   // its status, what waits to be sent, and the edge of the field
            case "›": return Part(below, begins: false)   // what was asked last stays at the top
            default: return nil
            }
        }
        return Part(below, begins: false)
    }
    private static let asks = HeldRegex(/^(› \d+\.|\ +›|•)/)
    private static let waits = HeldRegex(/^• (Messages to be submitted|Queued follow-up)/)
    private static let note = HeldRegex(
        /^• (Context compacted|Model changed to|Auto-reviewer|Goal [a-z ]+ Objective:|Goal cleared$)/)

    /// The whole message by Codex's colours. Code has one, and so do words that are bold or italic, a list's marks and
    /// a quote. A block of code in a language Codex doesn't know has none.
    static func told(_ rows: [DrawnRow], columns: Int, grown: Set<Int>) -> [DrawnRow] {
        var out = rows, quote: String?
        for (index, row) in rows.enumerated() {
            let looks = row.looks, text = row.text
            guard let first = looks.first else {
                quote = nil
                continue
            }
            // A quote goes on in its colour, without its mark.
            if row.words.pieces.first?.text.hasPrefix("> ") == true {
                quote = first.ink
            } else if !looks.contains(where: { $0.ink == quote }) {
                quote = nil
            }
            if first.ink != nil, first.isBold || first.isItalic, let mark = text.prefixMatch(of: hashes.regex) {
                out[index] = row.dropping(mark.0.count).plain
                out[index].kind = .heading(mark.1.count)
            } else if text.hasPrefix("━"), index > 0 {
                // Its cells stand one column in. Text after it has no blank row before it as long as it is written.
                let end = rows[index...].firstIndex { !" ━─".contains($0.text.first ?? "|") } ?? rows.count
                let head = rows[..<index].lastIndex(where: \.isBlank) ?? -1
                for index in (head + 1)..<end { out[index].kind = .table }
            } else if index == 0 || rows[index - 1].isBlank || out[index - 1].kind == .code, !row.hasOwnMark,
                looks.allSatisfy({ $0.ink != nil && !$0.isBold && !$0.isItalic && !$0.isUnderlined })
            {
                out[index].kind = .code
            }
            for (at, piece) in out[index].pieces.enumerated() {
                let look = piece.look
                out[index].pieces[at].look.isCode =
                    look.ink != nil && look.ink != quote && !look.isBold && !look.isItalic && !look.isUnderlined
                    && !piece.text.contains(sign.regex)
            }
            if quote != nil, !row.words.text.hasPrefix(">") {
                out[index].pieces = row[0..<row.blanks].pieces + [.init(text: "> ")] + out[index].words.pieces
            }
        }
        // A paragraph that begins with a name in code looks like a block of it until its next word comes.
        if out.last?.kind == .code, out.dropLast().last?.isBlank != false { out.removeLast() }
        return apart(plainCode(out, columns: columns, grown: grown), columns: columns)
    }
    private static let hashes = HeldRegex(/(#{1,6})(?:\ |$)/), sign = HeldRegex(/^ *([•>☐☑━─—]*|\d+\.) *$/)

    /// Finds the code without colours: a row of it ends where the next word would have fitted. So do lines of text that
    /// were broken by hand, but they grow. The text after code has no blank row before it as long as it is written.
    private static func plainCode(_ rows: [DrawnRow], columns: Int, grown: Set<Int>) -> [DrawnRow] {
        var out = rows
        for block in rows.indices.split(whereSeparator: { !rows[$0].isPlain }) {
            let block = block.prefix { !grown.contains($0) }
            // The last row may be the first words of a paragraph.
            let breaks = zip(block, block.dropFirst()).contains {
                $1 < rows.count - 1 && rows[$0].fits(rows[$1], in: columns)
            }
            // Under code only more of it is set in further.
            let above = out[..<block.startIndex].reversed().prefix { $0.isBlank || $0.kind == .code }
            let margin = above.filter { !$0.isBlank }.map(\.blanks).min()
            let isMore = rows[block].first.map { $0.blanks > margin ?? .max } == true
            guard breaks || isMore || rows[block].contains(where: { $0.text.contains(plain.regex) }) else { continue }
            for index in block { out[index].kind = .code }
            // The last row may be the first words after the code, which haven't grown yet. The next look tells.
            if block.endIndex == rows.count, block.count > 1 { out.removeLast() }
        }
        return out
    }
    /// A command, a tree of folders, a drawing, or columns: a list, a quote and a table have colours.
    private static let plain = HeldRegex(/^(\$|>)\ |^ *[─-╿]|\S\ {3,}\S/)

    /// Sets the paragraph that is still written apart, for it has no blank row before it yet. It begins at the margin
    /// under an item or a quote, or where its first word would have fitted on the row above. Where more rows begin so,
    /// the text breaks its lines itself, and the last one may be another of them.
    private static func apart(_ rows: [DrawnRow], columns: Int) -> [DrawnRow] {
        let start = (rows.lastIndex(where: \.isBlank) ?? -1) + 1
        let starts = rows.indices.dropFirst(start + 1).filter {
            rows[$0].kind == .words && rows[$0 - 1].kind == .words && !rows[$0].isMarked
        }
        let under = starts.last { rows[$0].blanks == 0 && (rows[$0 - 1].isMarked || rows[$0 - 1].blanks > 0) }
        let early = starts.filter { rows[$0 - 1].fits(rows[$0], in: columns) }
        var out = rows
        if let begin = under ?? (early.count == 1 ? early.first : nil) { out.insert(DrawnRow(), at: begin) }
        return out
    }
}

// MARK: Grok

extension DrawnWords {
    /// Grok's: five columns in, its first row with the time at the right. Steps and thoughts have marks of their own.
    static func grok(_ screen: [DrawnRow]) -> Part? {
        guard let field = screen.lastIndex(where: { $0.text.hasPrefix("  ╭") }),
            let status = screen[..<field].lastIndex(where: { $0.text.contains(working.regex) })
        else { return nil }
        var below: [DrawnRow] = []
        for (index, row) in screen[..<status].enumerated().reversed() {
            let at = row.text.prefix { $0 == " " }.count
            if row.text.contains(number.regex) {   // it waits to be sent
                below = []
            } else if row.text.contains(ended.regex) {   // from before: an agent or a command of its woke it
                break
            } else if row.isBlank || at >= 5 && !"◆◈❯▲".contains(row.text.dropFirst(at).first ?? " ") {
                below.append(row)
                // One that broke off stands above it: Grok writes it anew.
                if row.text.contains(clock.regex), screen[..<index].last?.isBlank != false { break }
            } else {
                break
            }
        }
        var part = Part(below, begins: false)
        guard let first = part.rows.first else { return nil }
        if let time = first.text.firstMatch(of: clock.regex) {
            part.begins = true
            part.rows[0] = first[0..<first.text.distance(from: first.text.startIndex, to: time.range.lowerBound)]
        }
        // Code stands on a ground of its own, and what is marked has another colour than the status and the text.
        let ground = first.pieces.first?.look.ground, ink = screen[status].looks.first?.ink
        part.rows = part.rows.compactMap { row in
            var row = row.dropping(5)
            guard !row.text.contains(copies.regex) else { return nil }
            if let own = row.looks.first?.ground, own != ground {
                row.kind = .code
            } else if let own = heading(row, ink) {
                row = row.plain
                row.kind = .heading(own.isColoured ? 2 : 4)
            }
            for at in row.pieces.indices where row.pieces[at].look.isBold && row.pieces[at].look.ink != ink {
                (row.pieces[at].look.isBold, row.pieces[at].look.isCode) = (false, true)
            }
            for at in row.pieces.indices.dropLast()
            where row.pieces[at].look.isUnderlined && row.pieces[at].look.link == nil {
                row.pieces[at].look.link = row.pieces[at + 1].text.wholeMatch(of: address.regex).map { String($0.1) }
            }
            return row
        }
        // So does a name in code that a paragraph begins with, until its next word comes.
        if case .heading = part.rows.last?.kind, part.rows.last?.text.contains(" ") == false { part.rows.removeLast() }
        return part
    }
    /// How a heading looks: bold, not in the text's `ink`. So does a name in code, but it has no blank of its own at
    /// its side, as a heading's words have next to a name or a link.
    private static func heading(_ row: DrawnRow, _ ink: String?) -> DrawnRow.Look? {
        let isOwn = { (look: DrawnRow.Look) in look.isBold && look.ink != ink }
        if let part = row.pieces.first(where: { isOwn($0.look) && ($0.text.first == " " || $0.text.last == " ") }) {
            return part.look
        }
        return row.looks.allSatisfy(isOwn) ? row.looks.first : nil
    }
    private static let working = HeldRegex(/^ {4}[⠁-⣿]\ /), number = HeldRegex(/^ {4}#\d+\ /)
    /// What it says of its turn under its words, at their margin.
    private static let ended = HeldRegex(
        /^ {5}(Worked for \d|Turn (cancelled b|failed in \d|blocked by )|Agent was unable to make |Context \d+% full\.)/
    )
    private static let clock = HeldRegex(/\ {2,}\d{1,2}:\d\d( [AP]M)?$/), copies = HeldRegex(/^◇ \S+ +\[Copy/)
    private static let address = HeldRegex(/\ \((\S+)\)/)
}

// MARK: Copilot

extension DrawnWords {
    /// Copilot's: one column in, with nothing before it. It is what comes after the last step, thought or prompt, each
    /// with a mark of its own and a blank row under it.
    static func copilot(_ screen: [DrawnRow]) -> Part? {
        // Its field has a frame, or only a line above and one below when no window told it the terminal's colours.
        guard let field = screen.lastIndex(where: { $0.text.hasPrefix("╻") || $0.text.hasPrefix("❯") }),
            let folder = screen[..<field].lastIndex(where: { !$0.isBlank && !$0.text.hasPrefix("─") })
        else { return nil }
        var below: [DrawnRow] = [], begins = false
        for row in screen[1..<max(folder, 1)].reversed() {
            let row = row.text.hasSuffix("┃") ? row[0..<row.text.count - 1].trimmed : row   // the scroll bar
            if row.isBlank || row.text.hasPrefix("  ") || !"●○◎◉✗!⌄❯▀".contains(row.text.dropFirst().first ?? " ") {
                guard row.isBlank || row.text.hasPrefix(" ") else { break }   // the greeting's frame
                // "[Image: shot.png …]", and what Copilot says of an answer that broke off.
                if row.isBlank || !row.looks.allSatisfy(\.isDim) && row.text != " Incomplete response" {
                    below.append(row)
                }
            } else if below.contains(where: { $0.text.hasPrefix("   └ [pending") }) {
                below = []   // it waits to be sent
            } else {
                // What came of a step stands right under it, and so does a message under the prompt.
                while !row.text.hasPrefix(" ▀"), below.last?.isBlank == false { below.removeLast() }
                begins = true
                break
            }
        }
        // In code a sign has the colour of what is after it. In a list, a quote and a table it has its own, or none.
        let code = below.split(whereSeparator: \.isBlank).filter { $0.contains(where: \.isColoured) }
        let rows = below.indices.map { index in
            var row = below[index].dropping(1)
            for at in row.pieces.indices where row.pieces[at].look.ground != nil {
                row.pieces[at].look.isCode = true
                row.pieces[at].text = row.pieces[at].text.trimmingCharacters(in: .whitespaces)
            }
            if row.isBlank || row.isMarked && !code.contains(where: { $0.indices.contains(index) }) {
                return row
            } else if row.looks.allSatisfy(\.isBold), below[..<index].last?.isBlank != false,
                below[(index + 1)...].first?.isBlank != false
            {
                let level = row.looks.allSatisfy(\.isUnderlined) ? 1 : 3
                row = row.plain
                row.kind = .heading(level)
            } else if row.looks.contains(where: {
                // Its signs are grey, and a comment is among the 16 colours of any terminal, where words have none.
                ($0.isColoured || $0.ink?.hasPrefix("5;") == true) && $0.ground == nil && !$0.isUnderlined
            }) {
                row.kind = .code
            }
            return row
        }
        return Part(rows, begins: begins)
    }
}

// MARK: Muse

extension DrawnWords {
    /// Muse's: two columns in, its first row with a bold mark of the text's own colour, which is `ink`. A step's mark
    /// has another, and that of its status isn't bold.
    static func muse(_ screen: [DrawnRow], _ ink: inout String?) -> Part? {
        guard let field = screen.lastIndex(where: { $0.text.hasPrefix("❯") && $0.looks.first?.ground == nil }),
            field > 0, let foot = screen.last(where: { !$0.isBlank })
        else { return nil }
        // The field's title and the row under it have the colours of what isn't said.
        let title = screen[field - 1], aside = (title.looks + foot.looks).map(\.ink)
        let grey = title.pieces.first { $0.text.contains(where: \.isLetter) }?.look.ink
        var below: [DrawnRow] = [], rest: [DrawnRow.Piece] = [], under = ""
        for var row in screen[..<(field - 1)].reversed() {
            row.pieces += rest
            rest = []
            defer { under = row.text }
            guard let mark = row.looks.first, !row.text.hasPrefix("  ") else {
                // A note without a mark is as grey as a quote. Its plan has a line under its last words.
                let isNote = !row.isBlank && row.looks.allSatisfy { $0.ink == grey } && !row.words.text.hasPrefix("│")
                if isNote || row.text.contains(plan.regex) { below = [] } else { below.append(row.dropping(2)) }
                continue
            }
            guard row.text.hasPrefix("◆") else {
                if mark.ground != nil { return nil }   // what was asked
                // The terminal broke a long line of code, or it is a box of Muse's own.
                if row.text.first.map("┌│└".contains) == true { below = [] } else { rest = row.pieces }
                continue
            }
            // A note is of one look with its mark, a command of the user's has a "!", and what waits to be sent stands
            // in a box.
            if mark.isBold, !aside.contains(mark.ink), row.looks.count > 1, !row.text.hasPrefix("◆ ! "),
                !under.hasPrefix("└")
            {
                ink = mark.ink
                return Part(below + [row.dropping(2)], begins: true)
            }
            below = []
        }
        return Part(below, begins: false)
    }

    /// The whole message by Muse's colours. Code is set in by two columns more than the words it stands under, and what
    /// is marked isn't in the text's `ink`.
    static func marked(_ rows: [DrawnRow], _ ink: String?) -> [DrawnRow] {
        var out = rows, items: [Int] = []   // where the words of each list item still open stand
        for (index, row) in rows.enumerated() where !row.isBlank {
            let blanks = row.blanks, first = row.words.pieces[0], begins = index == 0 || rows[index - 1].isBlank
            let quote = first.text.hasPrefix("│") ? first.look.ink : nil
            items.removeAll { $0 > blanks }
            if blanks <= items.last ?? 0, first.text.contains(point.regex) {
                items.append(blanks + first.text.count)
            } else if blanks > 0 {
                // After a list it stands where the words of an item would, which have one more colour at most.
                let block = begins ? rows[index...].prefix { !$0.isBlank } : []
                let inks = Set(block.flatMap(\.looks).filter(\.isPlain).map(\.ink)).subtracting([ink])
                if blanks == items.last, inks.count > 1 { items.removeLast() }
                // Without a language its blanks have its colour, too.
                if blanks >= (items.last ?? 0) + 2 || quote == nil && !row.pieces[0].text.allSatisfy({ $0 == " " }) {
                    out[index] = row.dropping(2)
                    out[index].kind = .code
                    continue
                }
            }
            for (at, piece) in row.pieces.enumerated() {
                let look = piece.look
                out[index].pieces[at].look.isCode = look.isPlain && look.ink != ink && look.ink != quote
            }
            let looks = row.looks, ends = index == rows.count - 1
            guard blanks == 0, begins, ends || rows[index + 1].isBlank, !looks.contains(where: { $0.ink == ink }),
                let look = looks.first(where: { !$0.isPlain && $0.link == nil })
            else { continue }
            // A paragraph may begin with bold words: the next ones tell.
            if ends, look.isBold, !look.isItalic, !look.isUnderlined { continue }
            out[index].kind = .heading(!look.isBold ? 4 : look.isItalic ? 3 : look.isUnderlined ? 1 : 2)
            for at in row.pieces.indices {
                (out[index].pieces[at].look.isBold, out[index].pieces[at].look.isItalic) = (false, false)
            }
        }
        return out
    }
    private static let point = HeldRegex(/^(•|\d+\.) ?$/), plan = HeldRegex(/^\ \ ◆ Plan \d+\/\d+ ·/)
}

extension DrawnRow {
    /// How its words look, without the blanks between them.
    var looks: [Look] { pieces.filter { $0.text.contains { $0 != " " } }.map(\.look) }
    /// Its words alone.
    fileprivate var plain: DrawnRow {
        var row = self
        row.pieces = [Piece(text: text)]
        return row
    }
    /// Whether it is a list's item, a quote, a line or a table's row.
    fileprivate var isMarked: Bool { text.contains(Self.mark.regex) }
    private static let mark = HeldRegex(/^ *([•✓>☐☑━─—│┌├└]|\d+\.\ )/)
    /// Whether it begins with a list's mark or a quote as Codex draws them: a mark has a colour of its own, and a
    /// quote's is that of its words. In code a sign goes with what is after it, and a `>` stands alone.
    fileprivate var hasOwnMark: Bool { words.pieces.first?.text.contains(Self.own.regex) == true }
    private static let own = HeldRegex(/^>\ |^([•☐☑━─—]+|\d+\.) *$/)
    /// Whether its first words are of one colour with what stands before them.
    fileprivate var isColoured: Bool {
        guard let first = words.pieces.first, first.look.ground == nil, !first.look.isUnderlined else { return false }
        return first.look.isColoured && first.text.contains(where: \.isLetter)
    }
    /// Whether the first word of `next` would have stood on this row as well, had the text gone on there.
    fileprivate func fits(_ next: DrawnRow, in columns: Int) -> Bool {
        Cells.count(text) + 1 + Cells.count(next.words.text.prefix { $0 != " " }) <= columns
    }
    fileprivate var isPlain: Bool { kind == .words && !isBlank && pieces.allSatisfy { $0.look == Look() } }
}

extension DrawnRow.Look {
    fileprivate var isPlain: Bool { !isBold && !isItalic && !isUnderlined }
    /// Whether its colour is one, not a grey.
    fileprivate var isColoured: Bool {
        guard let parts = ink?.split(separator: ";").compactMap({ Int($0) }) else { return false }
        guard parts.first == 2, parts.count == 4 else { return ![0, 7, 8, 15].contains(parts.last) }
        return (parts[1...].max() ?? 0) - (parts[1...].min() ?? 0) > 15
    }
}
