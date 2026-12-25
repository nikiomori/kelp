import Foundation
import SwiftMarkdown

/// The styles inside a paragraph or a heading, and their marks. Each mark is looked for in the text where the tree says
/// it should be, and hidden only when it's there.
extension PageReader {
    /// `quote`: how many quotes the paragraph is in.
    mutating func inlines(_ block: Markup, in words: NSRange, quote: Int) {
        let before = map.spans.count
        paragraph = ParagraphLines(source, words, quote)
        for child in block.children { read(child, inside: words) }
        plain(words, but: map.spans[before...].filter { $0.style.isWhole })
    }

    private mutating func read(_ node: Markup, inside outer: NSRange) {
        guard let found = node.range, let paragraph else { return }
        let to = min(paragraph.offset(found.upperBound.line - 1, found.upperBound.column), NSMaxRange(outer))
        // A link over several lines is given its last line with the column it has on its first.
        for line in stride(from: found.lowerBound.line - 1, through: paragraph.first, by: -1) {
            // A node inside another whose marks it shares in the tree (`***both***`) starts after them.
            let from = max(paragraph.offset(line, found.lowerBound.column), outer.location)
            if to > from, read(node, at: NSRange(location: from, length: to - from)) { return }
        }
    }

    /// Reads `node` at `range`; false when its marks aren't there.
    private mutating func read(_ node: Markup, at range: NSRange) -> Bool {
        let words = source.string(range)
        switch node {
        case is Strong: return span(node, range, .bold, words, ["**", "__"])
        case is Emphasis: return span(node, range, .italic, words, ["*", "_"])
        case is Strikethrough: return span(node, range, .strike, words, ["~~", "~"])
        case is InlineCode: return code(range, words)
        case let link as Link: return self.link(link, range, words)
        case let picture as Image where !draws: return self.picture(picture, range, words)
        case is InlineHTML where !draws:
            hide(range.location, NSMaxRange(range))
            return true
        default: return true
        }
    }

    private mutating func span(
        _ node: Markup, _ range: NSRange, _ style: PageMap.Style, _ words: String, _ marks: [String]
    ) -> Bool {
        guard let mark = marks.first(where: { words.hasPrefix($0) && words.hasSuffix($0) })?.utf16.count,
            range.length > mark * 2
        else { return false }
        let inner = NSRange(location: range.location + mark, length: range.length - mark * 2)
        add(range, inner, style)
        for child in node.children { read(child, inside: inner) }
        return true
    }

    private mutating func code(_ range: NSRange, _ words: String) -> Bool {
        let ticks = words.prefix { $0 == "`" }.count
        guard ticks > 0, range.length > ticks * 2, words.hasSuffix(String(repeating: "`", count: ticks)) else {
            return false
        }
        var inner = NSRange(location: range.location + ticks, length: range.length - ticks * 2)
        let inside = source.string(inner)
        // A space at both ends keeps a backtick apart from the marks, and isn't shown.
        if inside.hasPrefix(" "), inside.hasSuffix(" "), inside.contains(where: { $0 != " " }) {
            inner = NSRange(location: inner.location + 1, length: inner.length - 2)
        }
        add(range, inner, .code)
        return true
    }

    /// `[words](address)`, `[words][label]`, `[label]` or `<address>`.
    private mutating func link(_ link: Link, _ range: NSRange, _ words: String) -> Bool {
        let address = link.destination ?? ""
        if words.hasPrefix("<"), words.hasSuffix(">") {
            add(range, NSRange(location: range.location + 1, length: range.length - 2), .link(address))
            return true
        }
        guard words.hasPrefix("["), words.hasSuffix(")") || words.hasSuffix("]"), let length = Self.label(words),
            length > 0
        else { return false }
        let inner = NSRange(location: range.location + 1, length: length)
        add(range, inner, .link(address))
        for child in link.children { read(child, inside: inner) }
        return true
    }

    /// `![words](address)`, as it's written: a link with one more mark.
    private mutating func picture(_ picture: Image, _ range: NSRange, _ words: String) -> Bool {
        guard words.hasPrefix("!["), let length = Self.label(String(words.dropFirst())) else { return false }
        add(range, NSRange(location: range.location + 2, length: length), .link(picture.source ?? ""))
        return true
    }

    /// How long the words between a link's first `[` and its own `]` are, in UTF-16.
    private static func label(_ words: String) -> Int? {
        var deep = 0, escaped = false
        for (at, unit) in words.utf16.enumerated() {
            if escaped {
                escaped = false
                continue
            }
            switch unit {
            case 92: escaped = true
            case 91: deep += 1
            case 93:
                deep -= 1
                if deep == 0 { return at - 1 }
            default: break
            }
        }
        return nil
    }

    /// Words with no marks of their own: a backslash that keeps a mark from being one isn't shown, and an address is a
    /// link by itself. Not inside code and links (`but`).
    private mutating func plain(_ range: NSRange, but: [PageMap.Span]) {
        let words = source.string(range) as NSString
        /// The first `mark` from `from` on that isn't inside a style of `but` that `stands` tells.
        func find(_ mark: String, from: Int, _ stands: (PageMap.Span) -> Bool) -> Int? {
            var from = from
            while from < words.length {
                let found = words.range(of: mark, range: NSRange(location: from, length: words.length - from))
                guard found.length > 0 else { return nil }
                let at = range.location + found.location
                guard let over = but.first(where: { NSLocationInRange(at, $0.range) && stands($0) }) else {
                    return found.location
                }
                from = NSMaxRange(over.range) - range.location
            }
            return nil
        }
        var from = 0
        while let at = find("\\", from: from, { $0.style == .code }) {
            from = at + 2
            guard from <= words.length, let next = UnicodeScalar(words.character(at: at + 1)), next.isASCII,
                Character(next).isPunctuation || Character(next).isSymbol
            else { continue }
            hide(range.location + at, range.location + at + 1)
        }
        for start in ["http", "www."] {
            from = 0
            while let at = find(start, from: from, { _ in true }) {
                from = at + start.count
                let address = /(?:https?:\/\/|www\.)[^\s<>"`]*[^\s<>"`.,;:!?'()\]*_~]/
                guard let found = words.substring(from: at).prefixMatch(of: address) else { continue }
                let to = String(found.output), whole = NSRange(location: range.location + at, length: to.utf16.count)
                from = at + whole.length
                guard !but.contains(where: { NSIntersectionRange($0.range, whole).length > 0 }) else { continue }
                map.spans.append(
                    .init(range: whole, inner: whole, style: .link(start == "http" ? to : "https://" + to)))
            }
        }
    }

    private mutating func add(_ range: NSRange, _ inner: NSRange, _ style: PageMap.Style) {
        map.spans.append(.init(range: range, inner: inner, style: style))
        hide(range.location, inner.location)
        hide(NSMaxRange(inner), NSMaxRange(range))
    }
}

/// Where a paragraph's words are on its lines. cmark counts columns in the words it kept, without the spaces and quote
/// marks its further lines start with, and doesn't start a new line after a `\`: that column goes on from the last one.
struct ParagraphLines {
    let first: Int
    private let source: SourceLines, starts: [Int], base: Int

    init(_ source: SourceLines, _ words: NSRange, _ quote: Int) {
        self.source = source
        first = source.line(at: words.location)
        let last = max(first, source.line(at: NSMaxRange(words)))
        starts = [words.location] + (first..<last).map { source.start($0 + 1, past: quote) }
        base =
            source.string(NSRange(location: source.begin(first), length: words.location - source.begin(first))).utf8
            .count
    }

    /// The place in the text of a line and a UTF-8 column of cmark's.
    func offset(_ line: Int, _ column: Int) -> Int {
        var index = min(max(0, line - first), starts.count - 1), left = column - 1 - base
        while true {
            let at = starts[index], next = source.next(first + index)
            let words = source.string(NSRange(location: at, length: max(0, next - at)))
            guard left >= words.utf8.count, index + 1 < starts.count else {
                guard left > 0 else { return at }
                return at
                    + (words.utf8.index(words.startIndex, offsetBy: left, limitedBy: words.endIndex) ?? words.endIndex)
                    .utf16Offset(in: words)
            }
            left -= words.utf8.count
            index += 1
        }
    }
}

extension PageMap.Style {
    /// Code and links: what's inside is taken as it is.
    var isWhole: Bool {
        switch self {
        case .code, .link: true
        default: false
        }
    }
}
