import CoreBasics
import Foundation

/// What a key does on a page, as a change to its Markdown: only what it touches is written again. Every function takes
/// places in the text and gives nil when the text view's own typing does it right.
public struct PageWriter {
    public struct Edit: Equatable, Sendable {
        public var range: NSRange, text: String, selection: NSRange
        /// The styles of what's typed next, when the text around it doesn't say: after a space at the end of bold
        /// words, whose marks close before the space.
        public var typing: [PageMap.Style]?

        init(_ range: NSRange, _ text: String, caret: Int, typing: [PageMap.Style]? = nil) {
            self.range = range
            self.text = text
            selection = NSRange(location: caret, length: 0)
            self.typing = typing
        }

        /// The edit with its new lines ended as the file's are: the writer ends them with "\n".
        public func ended(_ lineBreak: String) -> Edit {
            func ended(_ words: String) -> String { words.replacing("\n", with: lineBreak) }   // not a "\r\n"'s own
            func place(_ at: Int) -> Int {
                let before = (text as NSString).substring(to: min(max(at - range.location, 0), text.utf16.count))
                return at + ended(before).utf16.count - before.utf16.count
            }
            var edit = self
            let start = place(selection.location)
            edit.selection = NSRange(location: start, length: place(NSMaxRange(selection)) - start)
            edit.text = ended(text)
            return edit
        }
    }

    let text: NSString, map: PageMap
    /// Whether the text is the words of a table's cell: marks at its start are only characters.
    let isCell: Bool

    public init(_ text: String, _ map: PageMap) { self.init(text, map, isCell: false) }
    init(_ text: String, _ map: PageMap, isCell: Bool) {
        self.text = text as NSString
        self.map = map
        self.isCell = isCell
    }

    // MARK: Places

    /// The rows of one paragraph: a row and those that go on after its line breaks.
    func paragraph(_ index: Int) -> ClosedRange<Int> {
        var first = index, last = index
        while first > 0, map.rows[first].continues { first -= 1 }
        while last + 1 < map.rows.count, map.rows[last + 1].continues { last += 1 }
        return first...last
    }

    /// Where a paragraph's words are.
    public func words(_ rows: ClosedRange<Int>) -> NSRange {
        NSUnionRange(map.rows[rows.lowerBound].text, map.rows[rows.upperBound].text)
    }

    func runs(_ rows: ClosedRange<Int>) -> PageRuns { PageRuns(text, map, words(rows)) }

    func string(_ from: Int, _ to: Int) -> String {
        text.substring(with: NSRange(location: from, length: max(0, to - from)))
    }
    func lineStart(_ location: Int) -> Int { text.lineRange(for: NSRange(location: location, length: 0)).location }
    func lineEnd(_ location: Int) -> Int {
        var end = 0
        text.getLineStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: location, length: 0))
        return end
    }
    /// Where the line after `location`'s starts, past a "\r\n" too.
    func nextLine(_ location: Int) -> Int { NSMaxRange(text.lineRange(for: NSRange(location: location, length: 0))) }

    /// What a row's line has before its words: its list's and quotes' marks, not a heading's.
    func lead(_ index: Int) -> String {
        let at = map.rows[index].text.location
        return string(lineStart(at), at).replacing(/#{1,6}[ \t]+$/, with: "")
    }

    /// A lead for the lines after its first: its list mark as spaces.
    static func indent(_ lead: String) -> String { String(lead.map { $0 == ">" || $0 == "\t" ? $0 : " " }) }

    /// A lead for the next item of its list, with an empty box and the next number.
    public static func next(_ lead: String) -> String? {
        guard let mark = lead.wholeMatch(of: /(.*?)([-*+]|(\d{1,9})([.)]))([ \t]+)(\[[ xX]\][ \t]+)?/) else {
            return nil
        }
        let number = mark.output.3.flatMap { Int($0) }.map { "\($0 + 1)\(mark.output.4 ?? ".")" }
        return "\(mark.output.1)\(number ?? String(mark.output.2))\(mark.output.5)\(mark.output.6 == nil ? "" : "[ ] ")"
    }

    /// A line of a lead with nothing after it.
    static func blank(_ lead: String) -> String {
        String(lead.reversed().drop { $0.isWhitespace }.reversed())
    }

    /// Whether the line after `location`'s (or the one before it) is there and has something on it.
    func isFollowed(_ location: Int) -> Bool {
        let next = nextLine(location)
        return next < text.length && !isBlank(next)
    }
    func isPreceded(_ location: Int) -> Bool {
        let start = lineStart(location)
        return start > 0 && !isBlank(start - 1)
    }
    private func isBlank(_ location: Int) -> Bool {
        string(lineStart(location), lineEnd(location)).allSatisfy { $0.isWhitespace || $0 == ">" }
    }

    /// What a paragraph has after its words: a heading's closing `##` or its underline, a comment that isn't shown.
    func tail(_ rows: ClosedRange<Int>) -> NSRange {
        let row = map.rows[rows.upperBound], end = NSMaxRange(row.text)
        guard case .heading = row.kind else {
            return NSRange(location: end, length: row.kind == .text ? lineEnd(end) - end : 0)
        }
        var last = lineEnd(end)
        let isUnderlined = !string(lineStart(row.text.location), row.text.location).contains("#")
        if isUnderlined, last < text.length {
            last = lineEnd(nextLine(last))
        }
        return NSRange(location: end, length: last - end)
    }

    /// The paragraph at `rows` written again from `runs`, the caret at `offset` of its words.
    func edit(_ range: NSRange, _ runs: PageRuns, caret offset: Int) -> Edit {
        let written = runs.written(caret: offset), before = runs.before(offset)
        let styles = before.styles.map { runs.marks[$0].style }.filter { !$0.isWhole }
        return Edit(
            range, written.text, caret: range.location + written.caret,
            typing: before.isSpace && !styles.isEmpty ? styles : nil)
    }

    // MARK: Typing

    /// `words` typed at `caret`, in the styles `typing` when they're chosen.
    public func type(_ words: String, at caret: Int, typing: [PageMap.Style]? = nil) -> Edit? {
        if let made = typeInCell(words, at: caret, typing: typing) { return made }
        let index = map.row(at: caret), row = map.rows[index]
        switch row.kind {
        case .code, .object, .source: return nil
        case .rule:
            let made = Edit(NSRange(location: lineEnd(caret), length: 0), "\n\n" + words, caret: 0)
            return moved(made, to: lineEnd(caret) + 2 + words.utf16.count)
        case .text, .heading: break
        }
        if let made = shortcut(words, at: caret, index) { return made }
        let isSpace = words.allSatisfy(\.isWhitespace)
        if isSpace, caret <= row.text.location, !row.continues {   // a space there is no part of the paragraph
            return Edit(NSRange(location: caret, length: 0), "", caret: caret)
        }
        let isAtMark = map.hidden(around: caret) != nil
        guard typing != nil || isAtMark else { return nil }
        let rows = paragraph(index)
        var runs = runs(rows)
        let offset = runs.offset(of: caret), styles: Set<Int>
        if let typing {
            styles = Set(typing.map { chosen($0, in: &runs, at: offset) })
        } else {
            // At a paragraph's start there's nothing before it to go on from: it's like its first words.
            styles =
                offset == 0 && !row.continues
                ? (runs.runs.first?.styles ?? []).filter { !runs.marks[$0].style.isWhole } : runs.styles(at: caret)
            // Outside of the marks beside it: they stay, but for a `_`, which isn't a mark next to a letter.
            let beside = map.hidden(around: caret).map { text.substring(with: $0) } ?? ""
            if styles.isEmpty, !beside.contains("_") || words.last?.isWordly != true { return nil }
        }
        runs.insert(words, at: offset, styles)
        return edit(self.words(rows), runs, caret: offset + words.utf16.count)
    }

    /// The number `style` has for words typed at `offset`: that of the words before the space there, which the style
    /// then goes on over, or a new one.
    private func chosen(_ style: PageMap.Style, in runs: inout PageRuns, at offset: Int) -> Int {
        let end = runs.cut(at: offset)
        var first = end
        while first > 0, runs.runs[first - 1].words.allSatisfy(\.isWhitespace) { first -= 1 }
        if first > 0, let last = runs.runs[first - 1].words.last, last.isWhitespace {
            let run = runs.runs[first - 1], spaces = run.words.reversed().prefix { $0.isWhitespace }.count
            let start = runs.runs[..<first].reduce(0) { $0 + $1.length } - spaces
            _ = runs.cut(at: start)
            return chosen(style, in: &runs, at: offset)
        }
        guard first > 0, let same = runs.runs[first - 1].styles.first(where: { runs.marks[$0].style == style }) else {
            return runs.add(style)
        }
        for index in first..<end { runs.runs[index].styles.insert(same) }
        return same
    }

    /// Marks typed at a paragraph's start that Markdown would only take later, or take for more than was meant.
    private func shortcut(_ words: String, at caret: Int, _ index: Int) -> Edit? {
        let row = map.rows[index], start = row.text.location
        guard !isCell, caret > start, !row.continues, row.kind == .text else { return nil }
        let before = string(start, caret), isAlone = NSMaxRange(row.text) == caret
        switch (words, before) {
        case (" ", "[]"), (" ", "[ ]"), (" ", "[x]"):
            if case .box = row.marker { return nil }
            let box = (row.marker == nil ? "- " : "") + (before == "[x]" ? "[x] " : "[ ] ")
            return Edit(NSRange(location: start, length: caret - start), box, caret: start + box.utf16.count)
        case ("-", "--") where isAlone && lead(index).isEmpty:
            let made = "---\n\n" + (isFollowed(caret) ? "\n" : "")
            return Edit(row.text, made, caret: start + 5)
        case ("`", "``") where isAlone:
            let indent = Self.indent(lead(index))
            let made = "```\n\(indent)\n\(indent)```" + (isFollowed(caret) ? "\n" : "")
            return Edit(row.text, made, caret: start + 4 + indent.utf16.count)
        case (" ", _) where before.allSatisfy { $0 == "#" } && before.count <= 6:
            // A heading is one line: the paragraph's others come up to it.
            let rows = paragraph(index), whole = self.words(rows)
            guard string(whole.location, NSMaxRange(whole)).contains(where: \.endsLine) else { return nil }
            var runs = runs(rows)
            runs.join()
            runs.insert(" ", at: caret - start, [])
            return edit(whole, runs, caret: caret - start + 1)
        default: return nil
        }
    }

    func moved(_ edit: Edit, to caret: Int) -> Edit {
        var edit = edit
        edit.selection = NSRange(location: caret, length: 0)
        return edit
    }
}

extension PageRuns {
    /// Every line break a space.
    mutating func join() {
        for index in runs.indices {
            runs[index].words = runs[index].words.replacing(/[ \t]*\\?(?:\r\n|\n)[ \t>]*/, with: " ")
        }
    }
}
