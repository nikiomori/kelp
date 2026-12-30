import Foundation
import SwiftMarkdown

/// The lines no block of the tree has: blank ones, and what cmark takes out (a link's definition).
extension PageReader {
    /// Gives every line to a row. The blank line two blocks need between them isn't shown, and is the next row's; of
    /// more than one, every other is an empty paragraph to type on, as Return makes them.
    mutating func fillGaps() {
        let known = map.rows.sorted { $0.range.location < $1.range.location }
        map.rows = []
        var line = 0
        for row in known {
            let first = source.line(at: row.range.location)
            guard first >= line else { continue }   // two blocks on one line: the first has it
            gap(line..<first, before: row)
            line = max(first + 1, source.line(at: max(row.range.location, NSMaxRange(row.range) - 1)) + 1)
        }
        gap(line..<source.count, before: nil)
        if map.rows.isEmpty { map.rows = [.init(range: NSRange(), text: NSRange(), kind: .text)] }
    }

    private mutating func gap(_ lines: Range<Int>, before next: PageMap.Row?) {
        var line = lines.lowerBound, waiting: Int?   // where the hidden blank lines start, for the row after them
        func start(_ own: Int) -> Int { waiting ?? own }
        while line < lines.upperBound {
            guard source.isBlank(line) else {
                map.isTied = true
                let from = source.begin(line)
                append(.source, from: start(from), text: NSRange(location: from, length: source.end(line) - from), line)
                waiting = nil
                line += 1
                continue
            }
            let run = line..<((line..<lines.upperBound).first { !source.isBlank($0) } ?? lines.upperBound)
            let atStart = run.lowerBound == 0, atEnd = run.upperBound == source.count
            for (index, blank) in run.enumerated() {
                let isLast = index == run.count - 1
                let isShown = index % 2 == (atStart ? 0 : 1) && (!isLast || atEnd)
                let from = source.begin(blank), end = source.end(blank)
                guard isShown else {
                    hide(from, source.next(blank))
                    waiting = start(from)
                    continue
                }
                hide(from, end)
                append(.text, from: start(from), text: NSRange(location: end, length: 0), blank)
                waiting = nil
            }
            line = run.upperBound
        }
        if var next {
            let from = start(next.range.location)
            next.isApart = waiting != nil
            next.range = NSRange(location: from, length: NSMaxRange(next.range) - from)
            map.rows.append(next)
        } else if let waiting, let last = map.rows.indices.last {   // at the end: the last row's
            map.rows[last].range.length = source.length - map.rows[last].range.location
            // Its line break goes with them: nothing follows it to be kept apart.
            hide(NSMaxRange(map.rows[last].text), max(waiting, NSMaxRange(map.rows[last].text)))
        }
    }

    private mutating func append(_ kind: PageMap.Kind, from: Int, text: NSRange, _ line: Int) {
        let quote = source.text(line).prefix { $0 == ">" || $0 == " " }.filter { $0 == ">" }.count
        map.rows.append(
            .init(
                range: NSRange(location: from, length: source.next(line) - from), text: text, kind: kind,
                quote: kind == .text ? quote : 0))
    }
}

/// A text's lines, and the places cmark gives (a line and a UTF-8 column) in it.
struct SourceLines {
    /// The text as a String of Swift's own, and in UTF-16.
    private let text: String, units: [UInt16]
    /// Where each line starts in UTF-16, and where its words end (before \n or \r\n).
    private var starts = [0], ends: [Int] = []
    /// Where each line starts in UTF-8, and where each UTF-8 place is in UTF-16.
    private var bytes = [0], places: [Int] = []

    init(_ text: String) {
        // All at once: a String over a text view's text gives its characters one by one, which took most of a key's
        // time.
        let whole = text as NSString
        var units = [UInt16](repeating: 0, count: whole.length)
        whole.getCharacters(&units)
        let text = String(decoding: units, as: UTF16.self)
        (self.text, self.units) = (text, units)
        places.reserveCapacity(text.utf8.count + 1)
        var at = 0, previous: UInt8 = 0
        for byte in text.utf8 {
            places.append(at)
            if byte & 0xC0 != 0x80 { at += byte >= 0xF0 ? 2 : 1 }
            if byte == 10 {
                ends.append(at - (previous == 13 ? 2 : 1))
                starts.append(at)
                bytes.append(places.count)
            }
            previous = byte
        }
        ends.append(at)
        places.append(at)
    }

    var count: Int { starts.count }
    var length: Int { units.count }
    /// Where a line starts, where its words end, and where the next one starts.
    func begin(_ line: Int) -> Int { starts[line] }
    func end(_ line: Int) -> Int { ends[line] }
    func next(_ line: Int) -> Int { line + 1 < starts.count ? starts[line + 1] : length }
    func string(_ range: NSRange) -> String {
        let start = text.utf16.index(text.startIndex, offsetBy: range.location)
        return String(text[start..<text.utf16.index(start, offsetBy: range.length)])
    }
    func unit(_ at: Int) -> UInt16 { units[at] }
    /// Where `mark` is first in a part of the text.
    func first(_ mark: String, in part: Range<Int>) -> Int? {
        let mark = Array(mark.utf16)
        return part.dropLast(mark.count - 1).first { at in mark.indices.allSatisfy { units[at + $0] == mark[$0] } }
    }
    func text(_ line: Int) -> String { string(NSRange(location: starts[line], length: ends[line] - starts[line])) }
    func line(at offset: Int) -> Int { starts.firstIndex(past: { $0 > offset }) - 1 }
    /// Nothing but spaces and quote marks.
    func isBlank(_ line: Int) -> Bool {
        (starts[line]..<ends[line]).allSatisfy { [9, 32, 62].contains(units[$0]) }
    }

    /// Where a paragraph's line starts after its `quote` quote marks and its spaces (`indent` of them at most).
    func start(_ line: Int, past quote: Int, indent: Int = .max) -> Int {
        var at = starts[line], left = quote
        func skip(_ most: Int) {
            var skipped = 0
            while at < ends[line], skipped < most, [9, 32].contains(units[at]) {
                at += 1
                skipped += 1
            }
        }
        while left > 0 {
            let before = at
            skip(3)
            guard at < ends[line], units[at] == 62 else {
                at = before
                break
            }
            at += 1
            left -= 1
            if left > 0 || indent != .max { skip(1) }
        }
        skip(indent)
        return at
    }

    func offset(_ place: SourceLocation) -> Int {
        offset(byte: byte(min(place.line - 1, count - 1)) + place.column - 1)
    }
    /// Where a line starts in UTF-8 (the one after the last: the text's end), and where such a place is in UTF-16.
    func byte(_ line: Int) -> Int { line < bytes.count ? bytes[line] : places.count - 1 }
    func offset(byte: Int) -> Int { places[min(byte, places.count - 1)] }

    /// The text as cmark gets it: every character before the line `start` (front matter) is a space, and a line that
    /// waits for its first word has a stand-in for one. Without it an empty item (`- `) would underline the words above
    /// it as a heading, and a line break just made would be a `\`. It's at the line's end, so no place moves.
    func readable(from start: Int) -> String {
        let lines = (start..<count).map { line in
            text(line) + (isEmptyItem(line) || isAfterBreak(line) ? "\u{E000}" : "")
        }
        let blank = (0..<start).map { String(repeating: " ", count: ends[$0] - starts[$0]) }
        let text = (blank + lines).joined(separator: "\n")
        // cmark ends a line at a return as well, and would count those after it otherwise.
        return AsWritten.hidingTildes(text.utf8.contains(13) ? text.replacing("\r", with: " ") : text)
    }

    /// A list item's marks at `start`: where they end, how wide the gap after the `-` or `1.` is, and where the `[` of
    /// its box is. Character by character: a regex here is compiled at each line, which took most of a key's time.
    func item(at start: Int, _ line: Int) -> (end: Int, gap: Int, box: Int?)? {
        let end = ends[line]
        func unit(_ at: Int) -> unichar { at < end ? units[at] : 10 }
        func gap(_ at: Int) -> Int {
            var after = at
            while [9, 32].contains(unit(after)) { after += 1 }
            return after - at
        }
        var at = start
        if [42, 43, 45].contains(unit(at)) {   // * + -
            at += 1
        } else {
            while (48...57).contains(unit(at)), at - start < 9 { at += 1 }
            guard at > start, [41, 46].contains(unit(at)) else { return nil }   // ) .
            at += 1
        }
        let wide = gap(at)
        at += wide
        guard wide > 0, unit(at) == 91, [32, 88, 120].contains(unit(at + 1)), unit(at + 2) == 93,   // [ ] [x] [X]
            at + 3 == end || gap(at + 3) > 0
        else { return (at, wide, nil) }
        return (at + 3 + gap(at + 3), wide, at)
    }

    /// Where a line's words start, after its spaces and quote marks.
    private func words(_ line: Int) -> Int {
        (starts[line]..<ends[line]).first { ![9, 32, 62].contains(units[$0]) } ?? ends[line]
    }

    private func isEmptyItem(_ line: Int) -> Bool {
        guard ends[line] > starts[line], [9, 32].contains(units[ends[line] - 1]),
            let item = item(at: words(line), line)
        else { return false }
        return item.end == ends[line] && (1...4).contains(item.gap)
    }

    /// Whether a line has a code block's closing marks and nothing else, or those a heading is underlined with.
    func isFence(_ line: Int) -> Bool { marks("`~", on: line) >= 3 }
    func isUnderline(_ line: Int) -> Bool { marks("=-", on: line) > 0 }
    /// How many marks a line has, when it's nothing but one of `kinds`.
    private func marks(_ kinds: String, on line: Int) -> Int {
        let marks = text(line).trimmingPrefix { $0.isWhitespace || $0 == ">" }.reversed().drop { $0.isBlank }
        return kinds.contains { kind in marks.allSatisfy { $0 == kind } } ? marks.count : 0
    }

    /// Whether a blank line is the new one of a line break. Its paragraph ends there: another blank line is after it,
    /// or in a list the next item (then the new line has the item's spaces).
    func isAfterBreak(_ line: Int) -> Bool {
        guard line > 0, isBlank(line), !isBlank(line - 1),
            line + 1 == count || isBlank(line + 1)
                || ends[line] > starts[line] && (item(at: words(line + 1), line + 1)?.gap ?? 0) > 0
        else { return false }
        return text(line - 1).reversed().prefix { $0 == "\\" }.count % 2 == 1
    }
}

extension NSRange {
    /// `ranges` top to bottom, those that touch or overlap as one.
    static func joined(_ ranges: [NSRange]) -> [NSRange] {
        ranges.sorted { $0.location < $1.location }.reduce(into: []) { out, range in
            if let last = out.last, range.location <= NSMaxRange(last) {
                out[out.count - 1] = NSUnionRange(last, range)
            } else {
                out.append(range)
            }
        }
    }
}
