import Foundation

/// A CSV file's rows and where each one is in its text, so that changing a cell, adding a row or deleting one changes
/// that much of the file and no more: the rest keeps its quotes, blank lines, line breaks and BOM.
/// Places are in UTF-16, as the editor counts.
public struct CSVText: Sendable {
    /// A change to make in the text.
    public typealias Edit = (range: NSRange, text: String)

    /// The rows, the names first. A blank line isn't one; a row of empty cells is.
    public private(set) var rows: [[String]] = []
    /// What the cells are split by: what the first row has outside its quotes, a comma before a semicolon (which a
    /// European spreadsheet writes) before a tab. With `tabs` (a .tsv file) a tab comes first.
    public let separator: Character
    /// Where each row is, without its line break.
    private var places: [NSRange] = []

    /// Reads RFC 4180: quotes, doubled quotes, line breaks inside quotes. Spaces before a quote are let through; a
    /// quote further into a cell (`5" pipe`) is a quote and nothing more.
    public init(_ text: String, tabs: Bool = false) {
        let units = Self.units(text)
        var at = units.first == 0xFEFF ? 1 : 0   // Excel's CSV UTF-8 starts with a BOM
        let split = Self.separator(units, from: at, tabs: tabs)
        separator = Character(Unicode.Scalar(UInt8(split)))
        while at < units.count {
            var row: [String] = []
            row.reserveCapacity(rows.last?.count ?? 0)
            let (end, next) = Self.scan(units, from: at, split) { row.append(Self.value(units[$0], quoted: $1)) }
            if end > at {
                rows.append(row)
                places.append(NSRange(at..<end))
            }
            at = next
        }
    }

    // MARK: changes

    /// Puts `value` into cell `column` of row `row` and returns what that changes in `text`, the text read here; nil
    /// when the cell has it already. A cell in quotes stays in quotes, and one past the row's last is added to it.
    public mutating func set(_ value: String, row: Int, column: Int, in text: String) -> Edit? {
        let place = places[row], units = Self.units((text as NSString).substring(with: place))
        var cells: [Range<Int>] = []
        _ = Self.scan(units, from: 0, separator.utf16.first ?? 44) { cell, _ in cells.append(cell) }
        let missing = max(0, column - rows[row].count + 1), old = missing == 0 ? rows[row][column] : ""
        guard value != old else { return nil }
        rows[row] += Array(repeating: "", count: missing)
        rows[row][column] = value
        let cell = missing == 0 ? cells[column] : units.count..<units.count
        let was = String(decoding: units[cell], as: UTF16.self)
        let written = Self.written(
            was.contains("\r\n") ? value.replacingOccurrences(of: "\n", with: "\r\n") : value, separator,
            quoted: was.drop { $0 == " " }.first == "\"" || rows[row].count == 1 && value.isEmpty)
        let added = String(repeating: separator, count: missing) + written
        let range = NSRange(location: place.location + cell.lowerBound, length: cell.count)
        move(from: row, by: added.utf16.count - range.length)
        return (range, added)
    }

    /// Adds a row of empty cells under the last and returns what that changes in `text`; nil with no names to fill.
    public mutating func add(in text: String) -> Edit? {
        guard let names = rows.first?.count, let last = places.last else { return nil }
        let row = Array(repeating: "", count: names), written = Self.line(row, separator)
        let units = text.utf16.dropFirst(NSMaxRange(places[0])).prefix(2)   // the break the names' line ends with
        let lineBreak = units.first != 13 ? "\n" : units.last == 10 ? "\r\n" : "\r"
        rows.append(row)
        places.append(NSRange(location: NSMaxRange(last) + lineBreak.utf16.count, length: written.utf16.count))
        return (NSRange(location: NSMaxRange(last), length: 0), lineBreak + written)
    }

    /// Deletes the rows at `gone`, never the names, and returns what that changes in `text`, top to bottom: each goes
    /// with the line break before it, so the file ends as it did.
    public mutating func delete(_ gone: IndexSet, in text: String) -> [Edit] {
        let gone = gone.filteredIndexSet { $0 > 0 && rows.indices.contains($0) }, text = text as NSString
        var edits: [Edit] = [], left: [NSRange] = [], shift = 0
        for (index, place) in places.enumerated() {
            guard gone.contains(index) else {
                left.append(NSRange(location: place.location - shift, length: place.length))
                continue
            }
            let isPair =
                place.location > 1 && text.character(at: place.location - 1) == 10
                && text.character(at: place.location - 2) == 13
            let start = place.location - (isPair ? 2 : 1)
            edits.append((NSRange(start..<NSMaxRange(place)), ""))
            shift += NSMaxRange(place) - start
        }
        rows = rows.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        places = left
        return edits
    }

    /// Row `row` grew by `change`, and the rows under it moved by as much.
    private mutating func move(from row: Int, by change: Int) {
        places[row].length += change
        for index in places.indices.dropFirst(row + 1) { places[index].location += change }
    }

    // MARK: writing

    /// A row as a line, without its line break.
    static func line(_ row: [String], _ separator: Character) -> String {
        row.map { written($0, separator, quoted: row.count == 1 && $0.isEmpty) }.joined(separator: String(separator))
    }

    /// A cell as the file has it: in quotes when it holds the separator, a quote or a line break, or when it's to be
    /// (`quoted`), as a row of one empty cell without them is a blank line.
    private static func written(_ value: String, _ separator: Character, quoted: Bool) -> String {
        quoted || value.contains { $0 == separator || $0 == "\"" || $0.isNewline }
            ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
    }

    // MARK: reading

    private static func units(_ text: String) -> [UInt16] {
        // The editor's text is an NSString, which Swift's own UTF-16 view reads a unit at a time.
        let text = text as NSString, whole = NSRange(location: 0, length: text.length)
        return Array(unsafeUninitializedCapacity: whole.length) { buffer, count in
            if let start = buffer.baseAddress { text.getCharacters(start, range: whole) }
            count = whole.length
        }
    }

    /// Reads one row from `start`: calls `cell` with where each cell is and whether it's in quotes, and returns where
    /// the row ends and the next begins.
    private static func scan(
        _ units: [UInt16], from start: Int, _ separator: UInt16, cell: (_ at: Range<Int>, _ quoted: Bool) -> Void
    ) -> (end: Int, next: Int) {
        var at = start
        while true {
            let from = at
            let quoted = skipQuotes(units, &at)
            while at < units.count, units[at] != separator, units[at] != 10, units[at] != 13 { at += 1 }
            cell(from..<at, quoted)
            guard at < units.count else { return (at, at) }
            guard units[at] == separator else {
                let isPair = units[at] == 13 && at + 1 < units.count && units[at + 1] == 10
                return (at, at + (isPair ? 2 : 1))
            }
            at += 1
        }
    }

    /// Moves `at` from a cell's start past its closing quote, when the cell is in quotes (spaces may come first).
    private static func skipQuotes(_ units: [UInt16], _ at: inout Int) -> Bool {
        var quote = at
        while quote < units.count, units[quote] == 32 { quote += 1 }
        guard quote < units.count, units[quote] == 34 else { return false }
        at = quote + 1
        while at < units.count {
            at += 1
            guard units[at - 1] == 34 else { continue }
            guard at < units.count, units[at] == 34 else { break }
            at += 1   // a doubled quote is one of the value's
        }
        return true
    }

    private static func value(_ cell: ArraySlice<UInt16>, quoted: Bool) -> String {
        guard quoted, let open = cell.firstIndex(of: 34) else { return String(decoding: cell, as: UTF16.self) }
        var value = Array(cell[..<open]), at = open + 1, inside = true
        while at < cell.endIndex {
            let next = at + 1 < cell.endIndex ? cell[at + 1] : 0
            if inside, cell[at] == 34, next != 34 {
                inside = false
            } else if !(cell[at] == 13 && next == 10) {   // a line break is "\n" to who reads the cell
                value.append(cell[at])
                if inside, cell[at] == 34 { at += 1 }
            }
            at += 1
        }
        return String(decoding: value, as: UTF16.self)
    }

    private static func separator(_ units: [UInt16], from start: Int, tabs: Bool) -> UInt16 {
        let known: [UInt16] = tabs ? [9, 44, 59] : [44, 59, 9]
        var at = start, seen = Set<UInt16>(), starts = true
        while at < units.count, units[at] == 10 || units[at] == 13 { at += 1 }
        while at < units.count, units[at] != 10, units[at] != 13 {
            if starts, skipQuotes(units, &at) {
                starts = false
                continue
            }
            starts = known.contains(units[at])
            if starts { seen.insert(units[at]) }
            at += 1
        }
        return known.first(where: seen.contains) ?? known[0]
    }
}
