import Foundation
import SwiftMarkdown

/// Reads a Markdown text into a `PageMap`: cmark-gfm finds the blocks and the styles, as for the reading page, and the
/// marks around them are looked up in the text itself, because the tree doesn't say where they are.
struct PageReader {
    let source: SourceLines
    var map = PageMap(), hidden: [NSRange] = []
    /// The lines of the paragraph whose styles are being read.
    var paragraph: ParagraphLines?
    /// The marker of the list item being read, until its first row takes it.
    private var marker: PageMap.Marker?
    /// An address among words, and a line that defines a link or a footnote. Made once a page, and only for a page that
    /// asks: a regex literal is parsed again each time it's evaluated.
    lazy var address = /(?:https?:\/\/|www\.)[^\s<>"`]*[^\s<>"`.,;:!?'()\]*_~]/
    private lazy var definition = /[ >]*\[(?:\^[^\]]+\]:|[^\]]+\]:[ \t]*\S+(?:[ \t]+["'(].*)?\s*$)/

    /// Whether the page draws what isn't words (`PageMap.Object.page`).
    let draws: Bool

    init(_ text: String, draws: Bool = true) {
        source = SourceLines(text)
        self.draws = draws
    }

    /// Where a block is: how many lists and quotes it's inside.
    struct Place { var depth = 0, quote = 0 }

    mutating func read() -> PageMap {
        let start = frontMatter()
        for block in Document(parsing: source.readable(from: start), options: [.disableSmartOpts]).children {
            read(block, Place())
        }
        fillGaps()
        map.hidden = NSRange.joined(hidden)
        return map
    }

    // MARK: Blocks

    private mutating func read(_ block: Markup, _ place: Place) {
        guard let lines = lines(of: block) else { return }
        let start = offset(block)
        if start < source.length, [91, 94].contains(source.unit(start)) { tie(lines) }   // [ or ^[
        switch block {
        case let quote as BlockQuote:
            let isAlert = draws && alert(lines.lowerBound)
            if quote.childCount == 0 || isAlert { tie(lines) }
            guard !isAlert else { return add(object: .page, lines, place) }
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
        case _ where !draws: add(.source, lines, from: source.begin(lines.lowerBound), place)
        default: add(object: .page, lines, place)
        }
    }

    private mutating func read(item: Markup, number: Int?, _ place: Place) {
        guard let item = item as? ListItem, let lines = lines(of: item) else { return }
        let start = offset(item), line = lines.lowerBound
        let inside = Place(depth: place.depth + 1, quote: place.quote)
        if item.childCount == 0 { tie(lines) }
        guard let mark = source.item(at: start, line) else { return item.children.forEach { read($0, inside) } }
        // `-` or `1.` alone is a character being typed, until a space follows it.
        guard item.childCount > 0 else { return add(.text, lines, from: start, place) }
        marker = number.map { .number($0) } ?? .bullet
        if let box = mark.box, let state = item.checkbox { marker = .box(done: state == .checked, at: box) }
        for child in item.children { read(child, inside) }
        marker = nil
    }

    /// A paragraph's first lines, underlined as a heading or not, can define links for every block. cmark takes them
    /// out of the tree, and with them what may be all of an item or a quote.
    private mutating func tie(_ lines: ClosedRange<Int>) {
        let words = source.begin(lines.lowerBound)..<source.end(lines.upperBound)
        if source.first("]:", in: words) != nil { map.isTied = true }
    }

    private mutating func read(_ heading: Heading, _ lines: ClosedRange<Int>, _ place: Place) {
        let start = offset(heading), end = source.end(lines.lowerBound)
        let words = source.string(NSRange(location: start, length: max(0, end - start)))
        guard words.hasPrefix("#") else {   // underlined: `===` or `---` on the line after
            let last = max(lines.lowerBound, lines.upperBound - 1)
            add(.heading(heading.level), lines, from: start, to: source.end(last), place)
            hide(source.end(last), source.end(lines.upperBound))
            return inlines(
                heading, in: NSRange(location: start, length: source.end(last) - start), quote: place.quote)
        }
        // `#` alone is a character being typed, until a space follows it.
        let marks = words.prefix { $0 == "#" }.count, gap = words.dropFirst(marks).prefix { $0.isBlank }.count
        guard gap > 0 else { return add(.text, lines, from: start, place) }
        let from = start + marks + gap, to = start + marks + gap + Self.unclosed(words.dropFirst(marks + gap))
        hide(to, end)
        add(.heading(heading.level), lines, from: from, to: to, place)
        inlines(heading, in: NSRange(location: from, length: max(0, to - from)), quote: place.quote)
    }

    /// How long a heading's words are (in UTF-16) without the `##` that can close it.
    private static func unclosed(_ words: Substring) -> Int {
        let trimmed = words.dropLast(words.reversed().prefix { $0.isBlank }.count)
        let hashes = trimmed.reversed().prefix { $0 == "#" }.count, rest = trimmed.dropLast(hashes)
        guard hashes > 0, rest.last?.isBlank ?? true else { return words.utf16.count }
        return rest.dropLast(rest.reversed().prefix { $0.isBlank }.count).utf16.count
    }

    private mutating func read(_ paragraph: Paragraph, _ lines: ClosedRange<Int>, _ place: Place) {
        let start = offset(paragraph)
        let whole = NSRange(location: start, length: max(0, source.end(lines.upperBound) - start))
        let words = source.string(whole)
        // Footnotes, and links' definitions among them, are lines of their own: the Markdown reader takes them for
        // words.
        if words.first == "[",
            words.split(whereSeparator: \.endsLine).allSatisfy({ $0.prefixMatch(of: definition) != nil })
        {
            for line in lines { add(.source, line...line, from: source.start(line, past: place.quote), place) }
            return
        }
        let comment = words.utf8.contains(UInt8(ascii: "<")) ? comment(closing: paragraph, lines.upperBound) : nil
        let own = comment.map { source.string(NSRange(location: start, length: max(0, $0 - start))) }
        guard !drawn(paragraph.children.dropLast(comment == nil ? 0 : 1), own ?? words) else {
            return add(object: .page, lines, place)
        }
        var first = lines.lowerBound, from = start
        let before = map.rows.count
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
        add(.text, first...lines.upperBound, from: from, to: comment, place)
        if let comment { hide(max(from, comment), source.end(lines.upperBound)) }
        for index in map.rows.indices.dropFirst(before + 1) { map.rows[index].continues = true }
        let end = comment ?? NSMaxRange(whole)
        inlines(paragraph, in: NSRange(location: start, length: max(0, end - start)), quote: place.quote)
    }

    /// Where the comment a paragraph ends with starts, with the space before it: a note to a program about the line
    /// (a task's id), which isn't shown. Nil for a paragraph without one.
    private func comment(closing paragraph: Paragraph, _ line: Int) -> Int? {
        guard let html = Array(paragraph.children).last as? InlineHTML, html.rawHTML.hasPrefix("<!--") else {
            return nil
        }
        let words = source.text(line) as NSString, at = words.range(of: "<!--", options: .backwards).location
        guard at != NSNotFound else { return nil }   // it's over several lines
        // One space is the comment's: any other was typed after the words.
        let hasSpace = at > 0 && [9, 32].contains(words.character(at: at - 1))
        return source.begin(line) + at - (hasSpace ? 1 : 0)
    }

    /// Whether the reading page draws the paragraph: it has a picture, a formula or HTML in it.
    private func drawn(_ parts: @autoclosure () -> some Sequence<Markup>, _ words: String) -> Bool {
        // Without one of their marks the tree needn't be looked through.
        guard draws, words.utf8.contains(where: { "!<$".utf8.contains($0) }) else { return false }
        func has(_ markup: Markup) -> Bool {
            markup is Image || markup is InlineHTML || markup.children.contains(where: has)
        }
        if parts().contains(where: has) { return true }
        guard words.contains("$") else { return false }
        var math = MarkdownMath()
        _ = math.takeOut(words.replacing("\r\n", with: "\n"))   // it goes line by line, as in `MarkdownHTML.render`
        return !math.formulas.isEmpty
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
        if draws, isFenced, ["mermaid", "math"].contains(code.language?.lowercased()) {
            return add(object: .page, lines, place)
        }
        guard isFenced else {
            let indent = first.prefix { $0 == " " || $0 == "\t" }.utf16.count
            return add(code: lines, over: lines, indent: indent, place)
        }
        let closing = lines.count > 1 && source.isFence(lines.upperBound)
        let inside = lines.lowerBound + 1...max(lines.lowerBound + 1, lines.upperBound - (closing ? 1 : 0))
        // A block with no line inside has nothing to type on: it shows as it's written.
        guard lines.count > (closing ? 2 : 1) else {
            return add(draws ? .source : .code(first: true, last: true), lines, from: start, place)
        }
        hide(start, source.next(lines.lowerBound))
        if closing { hide(source.end(inside.upperBound), source.end(lines.upperBound)) }
        add(
            code: inside, over: lines, indent: start - source.start(lines.lowerBound, past: place.quote, indent: 0),
            place)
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
        let isFenced = block is CodeBlock && ["```", "~~~"].contains(where: source.text(first).contains)
        while last > first, !isFenced, source.isBlank(last), !source.isAfterBreak(last) { last -= 1 }
        // These end for cmark on the line it reads next, which is another block's: a heading underlined, and code in a
        // list or a quote that isn't closed.
        // Limit: `---` four spaces in, which are words, is taken for the underline when that is right under it.
        if block is Heading, last > first + 1, source.isUnderline(last - 1) { last -= 1 }
        if isFenced, !source.isFence(last), let code = block as? CodeBlock {
            last = min(last, first + code.code.utf8.count { $0 == 10 })
        }
        return first < source.count ? first...last : nil
    }

    func offset(_ markup: Markup) -> Int { markup.range.map { source.offset($0.lowerBound) } ?? 0 }

    private func alert(_ line: Int) -> Bool {
        let words = source.text(line)
        return words.contains("[!") && words.contains(/^\s*>\s*\[!(?i)(note|tip|important|warning|caution)\]\s*$/)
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

extension Character {
    var isBlank: Bool { self == " " || self == "\t" }
}
