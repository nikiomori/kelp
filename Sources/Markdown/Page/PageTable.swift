import Foundation

/// A Markdown table as its lines and cells, to be typed in on a page. Everything is where it is in the text.
public struct PageTable: Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        /// Its words, and all there is between its bars.
        public var words: NSRange, inside: NSRange
    }
    struct Line: Equatable, Sendable {
        /// The line without its break, and where the row starts on it: after the marks of its list and quotes.
        var range: NSRange, start: Int
        var cells: [Cell]
    }
    /// A cell's row, the head's being 0, and column.
    public struct Place: Hashable, Sendable {
        public var row: Int, column: Int
        public init(row: Int, column: Int) { (self.row, self.column) = (row, column) }
    }
    public enum Side: Sendable { case left, center, right }

    public let range: NSRange
    public let sides: [Side]
    /// The head, the line under it, and the rows.
    let lines: [Line]
    public var columns: Int { sides.count }
    /// The cells of each row, the head first.
    /// Limit: a row with fewer cells than the head shows its last ones empty, and they can't be typed in.
    public let rows: [[Cell]]

    /// Reads the table at `range`; nil when its lines aren't one. `isItem`: its first line has a list's mark. `edited`
    /// is where something was just typed or deleted: a space there is part of its cell's words, as more are to come.
    init?(_ text: NSString, _ range: NSRange, isItem: Bool = false, edited: NSRange? = nil) {
        self.range = range
        var lines: [Line] = [], at = range.location
        while at < NSMaxRange(range) {
            var next = 0, end = 0
            text.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: at, length: 0))
            let line = NSRange(location: at, length: min(end, NSMaxRange(range)) - at)
            lines.append(Self.line(text, line, isItem: isItem && lines.isEmpty, edited))
            at = next
        }
        guard lines.count > 1, !lines[0].cells.isEmpty, lines[0].cells.count == lines[1].cells.count else { return nil }
        self.lines = lines
        sides = lines[1].cells.map { cell in
            let rule = text.substring(with: cell.words)
            return rule.hasSuffix(":") ? rule.hasPrefix(":") ? .center : .right : .left
        }
        let columns = sides.count
        rows = ([lines[0]] + lines[2...]).map { Array($0.cells.prefix(columns)) }
    }

    private static func line(_ text: NSString, _ range: NSRange, isItem: Bool, _ edited: NSRange?) -> Line {
        let words = text.substring(with: range), lead = isItem ? /[ \t>]*(?:(?:[-*+]|\d{1,9}[.)])[ \t]+)+/ : /[ \t>]*/
        let start = range.location + (words.prefixMatch(of: lead)?.output.utf16.count ?? 0)
        let last = words.reversed().prefix { $0.isWhitespace }.reduce(0) { $0 + $1.utf16.count }
        let end = max(start, NSMaxRange(range) - last)
        var cells: [Cell] = [], from = start
        if from < end, text.character(at: from) == bar { from += 1 }
        for at in from..<max(from, end) where text.character(at: at) == bar && text.character(at: at - 1) != backslash {
            cells.append(cell(text, from, at, edited))
            from = at + 1
        }
        if from < end { cells.append(cell(text, from, NSMaxRange(range), edited)) }
        return Line(range: range, start: start, cells: cells)
    }
    private static let bar: unichar = 124, backslash: unichar = 92

    private static func cell(_ text: NSString, _ from: Int, _ to: Int, _ edited: NSRange?) -> Cell {
        let inside = NSRange(location: from, length: to - from)
        func isBlank(_ at: Int) -> Bool { [9, 32].contains(text.character(at: at)) }
        var start = from, end = to
        while start < end, isBlank(start) { start += 1 }
        while end > start, isBlank(end - 1) { end -= 1 }
        // Nothing in it: what's typed goes after the space that keeps it from the bar.
        guard start < end else { return Cell(words: NSRange(location: min(from + 1, to), length: 0), inside: inside) }
        if let edited, edited.location > from, NSMaxRange(edited) <= to {
            (start, end) = (min(start, edited.location), max(end, NSMaxRange(edited)))
        }
        return Cell(words: NSRange(location: start, length: end - start), inside: inside)
    }

    // MARK: Places

    public subscript(place: Place) -> Cell? {
        rows.indices.contains(place.row) && rows[place.row].indices.contains(place.column)
            ? rows[place.row][place.column] : nil
    }

    /// Every cell with words of its own, a row after another.
    var cells: [Cell] { rows.flatMap { $0 } }

    /// The cell `location` is in: from the bar before it to the one after. In a line's marks it's the first one, and
    /// after its last bar the last. Nil outside the table.
    public func place(at location: Int) -> Place? {
        guard location >= range.location, location <= NSMaxRange(range) else { return nil }
        let line = max(0, lines.lastIndex { $0.range.location <= location } ?? 0), row = max(0, line - 1)
        let cells = rows[line == 1 ? 0 : row]
        guard !cells.isEmpty else { return nil }
        let after = line == 1 ? cells.count : cells.firstIndex { $0.inside.location > location } ?? cells.count
        return Place(row: line == 1 ? 0 : row, column: max(0, after - 1))
    }

    /// The cell whose words `location` is in or at an edge of.
    public func cell(at location: Int) -> Cell? {
        guard let cell = place(at: location).flatMap({ self[$0] }) else { return nil }
        return cell.words.location <= location && location <= NSMaxRange(cell.words) ? cell : nil
    }

    /// Every cell's place, a row after another.
    public var places: [Place] { rows.indices.flatMap { row in rows[row].indices.map { Place(row: row, column: $0) } } }

    /// The cell after `place`, a row after another, or the one before it.
    public func next(_ place: Place, back: Bool = false) -> Place? {
        let places = places
        guard let at = places.firstIndex(of: place), places.indices.contains(at + (back ? -1 : 1)) else { return nil }
        return places[at + (back ? -1 : 1)]
    }

    /// The cell of a row under or over `place`'s, or the row's last one when it's short.
    public func beside(_ place: Place, down: Bool) -> Place? {
        let row = place.row + (down ? 1 : -1)
        guard rows.indices.contains(row), !rows[row].isEmpty else { return nil }
        return Place(row: row, column: min(place.column, rows[row].count - 1))
    }
}

extension PageMap {
    /// The same with the table at `row` open: its cells' words show, in their styles, and nothing else of its lines.
    /// `isWhole` is false when a cell has what only the reading page draws (a picture, a formula, HTML): that shows as
    /// it's written.
    public func opening(_ row: Row, in text: String, edited: NSRange? = nil) -> (map: PageMap, isWhole: Bool)? {
        guard row.kind == .object(.table),
            let table = PageTable(text as NSString, row.text, isItem: row.marker != nil, edited: edited)
        else { return nil }
        let string = text as NSString, cells = table.cells.filter { !PageTable.isPlain(string, $0.words) }
        // Each cell a paragraph, after a character that keeps its marks from being a list's or a heading's.
        var source = "", starts: [Int] = []
        for cell in cells {
            starts.append(source.utf16.count + 1)
            source += "(" + string.substring(with: cell.words) + "\n\n"
        }
        let read = PageMap(source + definitions(in: text))
        var map = self, spans: [Span] = [], isWhole = true
        for (cell, start) in zip(cells, starts) {
            let paragraph = read.rows[read.row(at: start)], by = cell.words.location - start
            guard paragraph.kind == .text else {
                isWhole = false
                continue
            }
            let words = NSRange(location: start, length: cell.words.length)
            let span = read.spans.firstIndex(past: { $0.range.location >= start })
            spans += read.spans[span...].prefix { $0.range.location < NSMaxRange(words) }.map {
                Span(range: $0.range.moved(by), inner: $0.inner.moved(by), style: $0.style)
            }
            let mark = read.hidden.firstIndex(past: { NSMaxRange($0) > start })
            map.hidden += read.hidden[mark...].prefix { $0.location < NSMaxRange(words) }.map { $0.moved(by) }
        }
        map.hidden += table.marks(around: cells.map(\.words), in: string)
        map.hidden = NSRange.joined(map.hidden)
        let at = map.spans.firstIndex { $0.range.location > row.text.location } ?? map.spans.count
        map.spans.insert(contentsOf: spans, at: at)
        map.table = table
        return (map, isWhole)
    }
}

extension PageTable {
    /// Whether a cell has only words, without a character that can be a mark or part of an address. Most are so, and a
    /// table is read again at every key.
    fileprivate static func isPlain(_ text: NSString, _ words: NSRange) -> Bool {
        text.rangeOfCharacter(from: marks, range: words).length == 0
            && text.range(of: "www.", options: .caseInsensitive, range: words).length == 0
    }
    private static let marks = CharacterSet(charactersIn: "\\`*_~[]<>&:@$!|")

    /// The character after each cell's words, which stands for the rest of the cell's line. The last cell of a line can
    /// have none: the line's break ends it.
    public var ends: [Int] {
        lines.enumerated().flatMap { index, line in
            line.cells.prefix(index == 1 ? 0 : columns).map { NSMaxRange($0.words) }.filter {
                $0 < NSMaxRange(line.range)
            }
        }
    }

    /// The rest of the lines: bars and spaces, the line under the head with its break, and a backslash before a bar in
    /// a cell's words.
    fileprivate func marks(around words: [NSRange], in text: NSString) -> [NSRange] {
        var marks: [NSRange] = [], at = range.location
        func hide(to end: Int) { if end > at { marks.append(NSRange(location: at, length: end - at)) } }
        for (index, line) in lines.enumerated() {
            if index != 1 {
                for cell in line.cells.prefix(columns) {
                    hide(to: cell.words.location)
                    at = min(NSMaxRange(cell.words) + 1, NSMaxRange(line.range))
                }
                hide(to: NSMaxRange(line.range))
            } else if lines.count > 2 {
                hide(to: lines[2].range.location)
            } else {   // the head alone: its own break is the last one
                at = NSMaxRange(lines[0].range)
                hide(to: NSMaxRange(line.range))
            }
            at = index + 1 < lines.count ? lines[index + 1].range.location : at
        }
        for words in words {
            var from = words.location
            while from < NSMaxRange(words) {
                let left = NSRange(location: from, length: NSMaxRange(words) - from)
                let bar = text.range(of: "\\|", range: left)
                guard bar.length > 0 else { break }
                marks.append(NSRange(location: bar.location, length: 1))
                from = NSMaxRange(bar)
            }
        }
        return marks
    }
}
