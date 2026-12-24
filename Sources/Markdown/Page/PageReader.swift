import Foundation
import SwiftMarkdown

/// Reads a Markdown text into a `PageMap`: cmark-gfm finds the blocks and the styles, as for the reading page, and the
/// marks around them are looked up in the text itself, because the tree doesn't say where they are.
struct PageReader {
    let source: SourceLines
    var map = PageMap(), hidden: [NSRange] = []
    /// The marker of the list item being read, until its first row takes it.
    private var marker: PageMap.Marker?

    init(_ text: String) { source = SourceLines(text) }

    /// Where a block is: how many lists and quotes it's inside.
    struct Place { var depth = 0, quote = 0 }

    mutating func read() -> PageMap {
        let start = frontMatter()
        let options: ParseOptions = [.disableSmartOpts]
        // The lines the front matter had stay, blank, so every place the parser gives is a place in the text.
        let text = start == 0 ? source.string : source.blanked(before: start)
        for block in Document(parsing: text, options: options).children { read(block, Place()) }
        fillGaps()
        map.hidden = NSRange.joined(hidden)
        return map
    }

    // MARK: Blocks

    private mutating func read(_ block: Markup, _ place: Place) {
        guard let lines = lines(of: block) else { return }
        switch block {
        case let quote as BlockQuote:
            guard !alert(lines.lowerBound) else { return add(object: .page, lines, place) }
            let inside = Place(depth: place.depth, quote: place.quote + 1)
            // `>` alone is a character being typed, until something follows it.
            guard quote.childCount > 0 || source.text(lines.lowerBound).contains("> ") else {
                return add(.text, lines, from: offset(block), place)
            }
            guard quote.childCount > 0 else {
                return add(.text, lines, from: source.end(lines.lowerBound), inside)
            }
            for child in quote.children { read(child, inside) }
        case is UnorderedList, is OrderedList:
            let first = (block as? OrderedList).map { Int($0.startIndex) }
            for (index, item) in block.children.enumerated() {
                read(item: item, number: first.map { $0 + index }, place)
            }
        case let heading as Heading: read(heading, lines, place)
        case let paragraph as Paragraph: read(paragraph, lines, place)
        case let code as CodeBlock: read(code, lines, place)
        case is ThematicBreak: add(.rule, lines, from: offset(block), place)
        case is Table: add(object: .table, lines, place)
        default: add(object: .page, lines, place)
        }
    }

    private mutating func read(item: Markup, number: Int?, _ place: Place) {
        guard let item = item as? ListItem, let lines = lines(of: item) else { return }
        let start = offset(item), line = lines.lowerBound, end = source.end(line)
        let words = source.string(NSRange(location: start, length: max(0, end - start)))
        let inside = Place(depth: place.depth + 1, quote: place.quote)
        guard let mark = words.prefixMatch(of: /(?:[-*+]|\d{1,9}[.)])(?<gap>[ \t]*)(?<box>\[[ xX]\](?:[ \t]|$))?/) else {
            return item.children.forEach { read($0, inside) }
        }
        let empty = mark.range.upperBound == words.endIndex && item.childCount == 0 || mark.output.box != nil
        // `-` or `1.` alone is a character being typed, until a space follows it.
        if item.childCount == 0, mark.output.gap.isEmpty { return add(.text, lines, from: start, place) }
        marker = number.map { .number($0) } ?? .bullet
        if let box = mark.output.box, item.checkbox != nil || empty {
            let at = start + words[..<box.startIndex].utf16.count
            marker = .box(done: box.dropFirst().first != " ", at: at)
        }
        guard item.childCount > 0, !boxAlone(item, mark.output.box) else {
            return add(.text, line...line, from: start + words[..<mark.range.upperBound].utf16.count, inside)
        }
        for child in item.children { read(child, inside) }
        marker = nil
    }

    /// Whether an item is a box with no words yet, which cmark takes for the words "[ ]".
    private func boxAlone(_ item: ListItem, _ box: Substring?) -> Bool {
        guard box != nil, item.checkbox == nil, let words = item.child(at: 0) as? Paragraph else { return false }
        return item.childCount == 1 && words.plainText.trimmingCharacters(in: .whitespaces).count <= 3
    }

    private mutating func read(_ heading: Heading, _ lines: ClosedRange<Int>, _ place: Place) {
        let start = offset(heading), end = source.end(lines.lowerBound)
        let words = source.string(NSRange(location: start, length: max(0, end - start)))
        guard words.hasPrefix("#") else {   // underlined: `===` or `---` on the line after
            let last = max(lines.lowerBound, lines.upperBound - 1)
            add(.heading(heading.level), lines, from: start, to: source.end(last), place)
            hide(source.end(last), source.end(lines.upperBound))
            return inlines(heading, in: NSRange(location: start, length: source.end(last) - start))
        }
        // `#` alone is a character being typed, until a space follows it.
        guard let mark = words.prefixMatch(of: /#{1,6}[ \t]+/) else { return add(.text, lines, from: start, place) }
        let from = start + mark.output.utf16.count
        var to = end
        if let closing = words[mark.range.upperBound...].firstMatch(of: /(?:^|[ \t]+)#+[ \t]*$/) {
            to = start + words[..<closing.range.lowerBound].utf16.count
            hide(to, end)
        }
        add(.heading(heading.level), lines, from: from, to: to, place)
        inlines(heading, in: NSRange(location: from, length: max(0, to - from)))
    }

    private mutating func read(_ paragraph: Paragraph, _ lines: ClosedRange<Int>, _ place: Place) {
        let start = offset(paragraph)
        let whole = NSRange(location: start, length: max(0, source.end(lines.upperBound) - start))
        guard !drawn(paragraph, source.string(whole)) else { return add(object: .page, lines, place) }
        var first = lines.lowerBound, from = start
        for line in lines {
            let end = source.end(line)
            if line < lines.upperBound, let cut = hardBreak(line) {   // the row ends here, and the paragraph goes on
                hide(cut, end)
                add(.text, first...line, from: from, to: cut, place)
                first = line + 1
                from = source.start(first, past: place.quote)
                continue
            }
            guard line < lines.upperBound else { break }
            let next = source.start(line + 1, past: place.quote)
            map.joins.append(source.next(line) - 1)
            hide(end, source.next(line) - 1)   // the \r of \r\n
            hide(source.next(line), next)
        }
        add(.text, first...lines.upperBound, from: from, place)
        var continued = false
        for index in map.rows.indices where map.rows[index].range.location >= source.begin(lines.lowerBound) {
            map.rows[index].continues = continued
            continued = true
        }
        inlines(paragraph, in: whole)
    }

    /// Whether the reading page draws the paragraph: it has a picture, a formula or HTML in it.
    private func drawn(_ paragraph: Paragraph, _ words: String) -> Bool {
        func has(_ markup: Markup) -> Bool {
            markup is Image || markup is InlineHTML || markup.children.contains(where: has)
        }
        if has(paragraph) { return true }
        var math = MarkdownMath()
        return words.contains("$") && math.takeOut(words) != words
    }

    /// Where a line's hard break starts (`\` or two spaces at its end); nil for a line without one.
    private func hardBreak(_ line: Int) -> Int? {
        let words = source.text(line)
        if words.hasSuffix("\\") { return source.end(line) - 1 }
        let spaces = words.reversed().prefix { $0 == " " }.count
        return spaces >= 2 ? source.end(line) - spaces : nil
    }

    private mutating func read(_ code: CodeBlock, _ lines: ClosedRange<Int>, _ place: Place) {
        let first = source.text(lines.lowerBound), start = offset(code)
        let fence = source.string(NSRange(location: start, length: max(0, source.end(lines.lowerBound) - start)))
        let isFenced = fence.hasPrefix("```") || fence.hasPrefix("~~~")
        if isFenced, ["mermaid", "math"].contains(code.language?.lowercased()) { return add(object: .page, lines, place) }
        guard isFenced else {
            let indent = first.prefix { $0 == " " || $0 == "\t" }.utf16.count
            return add(code: lines, over: lines, indent: indent, place)
        }
        let closing = lines.count > 1
            && source.text(lines.upperBound).firstMatch(of: /^[\s>]*(?:`{3,}|~{3,})[ \t]*$/) != nil
        let inside = lines.lowerBound + 1...max(lines.lowerBound + 1, lines.upperBound - (closing ? 1 : 0))
        // A block with no line inside has nothing to type on: it shows as it's written.
        guard lines.count > (closing ? 2 : 1) else { return add(.source, lines, from: start, place) }
        hide(start, source.next(lines.lowerBound))
        if closing { hide(source.end(inside.upperBound), source.end(lines.upperBound)) }
        add(code: inside, over: lines, indent: start - source.start(lines.lowerBound, past: place.quote, indent: 0), place)
    }

    /// The lines of code `inside`, as rows; the first and the last also cover the block's fences (`lines`).
    private mutating func add(
        code inside: ClosedRange<Int>, over lines: ClosedRange<Int>, indent: Int, _ place: Place
    ) {
        for line in inside {
            let last = line == inside.upperBound
            let from = source.start(line, past: place.quote, indent: indent)
            let over = (line == inside.lowerBound ? lines.lowerBound : line)...(last ? lines.upperBound : line)
            if line > inside.lowerBound || lines == inside { hide(source.begin(line), from) }
            let kind = PageMap.Kind.code(first: line == inside.lowerBound, last: last)
            add(kind, over, from: from, to: source.end(line), place)
        }
    }

    // MARK: Rows

    private mutating func add(
        _ kind: PageMap.Kind, _ lines: ClosedRange<Int>, from: Int, to: Int? = nil, _ place: Place
    ) {
        let start = source.begin(lines.lowerBound), end = source.next(lines.upperBound)
        let until = max(from, to ?? source.end(lines.upperBound))
        if case .code = kind {} else { hide(start, from) }
        map.rows.append(
            .init(
                range: NSRange(location: start, length: end - start),
                text: NSRange(location: from, length: until - from), kind: kind, marker: marker, depth: place.depth,
                quote: place.quote))
        marker = nil
    }

    private mutating func add(object: PageMap.Object, _ lines: ClosedRange<Int>, _ place: Place) {
        let kept = hidden
        add(.object(object), lines, from: source.begin(lines.lowerBound), place)
        hidden = kept
    }

    mutating func hide(_ from: Int, _ to: Int) {
        if to > from { hidden.append(NSRange(location: from, length: to - from)) }
    }

    /// The lines a block is on, without the blank ones after it.
    private func lines(of block: Markup) -> ClosedRange<Int>? {
        guard let range = block.range else { return nil }
        let first = range.lowerBound.line - 1
        var last = range.upperBound.line - 1
        if range.upperBound.column <= 1 { last -= 1 }
        last = min(max(first, last), source.count - 1)
        let isFenced = block is CodeBlock && source.text(first).contains(/`{3}|~{3}/)
        while last > first, !isFenced, source.isBlank(last) { last -= 1 }
        return first < source.count ? first...last : nil
    }

    func offset(_ markup: Markup) -> Int { markup.range.map { source.offset($0.lowerBound) } ?? 0 }

    private func alert(_ line: Int) -> Bool {
        source.text(line).contains(/^\s*>\s*\[!(?i)(note|tip|important|warning|caution)\]\s*$/)
    }

    /// The `---` block a file can start with (a skill's name and description): its lines are code. Returns the first
    /// line after it.
    private mutating func frontMatter() -> Int {
        guard source.count > 2, source.text(0) == "---",
            let end = (1..<source.count).first(where: { source.text($0) == "---" }), end > 1,
            source.text(1).contains(/^[\w-]+:/)
        else { return 0 }
        hide(0, source.next(0))
        hide(source.end(end - 1), source.end(end))
        add(code: 1...end - 1, over: 0...end, indent: 0, Place())
        return end + 1
    }
}
