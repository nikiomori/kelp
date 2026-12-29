import Foundation

/// Where everything in a Markdown text is, so that the text can be shown and written on as a page: its rows, its
/// styles, and the marks that aren't shown. All ranges are in UTF-16 units (NSTextView). What the reader isn't sure of
/// stays as it's written: a mark shown is a small thing, a word hidden isn't.
public struct PageMap: Equatable, Sendable {
    /// One paragraph of the page: a paragraph with its soft line breaks joined, a heading, a list item, a line of code.
    /// The rows' ranges cover the text from end to end, each with the hidden blank lines before it.
    public struct Row: Equatable, Sendable {
        public internal(set) var range: NSRange
        /// What is typed on: after the row's marks, before its line break.
        public internal(set) var text: NSRange
        public internal(set) var kind: Kind
        /// What stands before the row in its list, and how many lists and quotes it's inside.
        public internal(set) var marker: Marker?
        public internal(set) var depth = 0, quote = 0
        /// The row goes on after a line break (`\` at the end of a line) in the same paragraph.
        public internal(set) var continues = false
        /// A blank line is over it: the items of such a list stand a little apart.
        public internal(set) var isApart = false
    }

    public enum Kind: Equatable, Sendable {
        case text, heading(Int), rule
        /// A line of code: whether it's its block's first and last.
        case code(first: Bool, last: Bool)
        /// Drawn whole, not typed on, until it's opened and its Markdown shows.
        case object(Object)
        /// Shown as it's written: a link's definition.
        case source
    }

    public enum Object: Equatable, Sendable {
        case table
        /// Pictures, HTML, formulas, diagrams and alerts, which the reading page draws.
        case page
    }

    public enum Marker: Equatable, Sendable {
        case bullet, number(Int)
        /// A task's box, and where its `[ ]` is.
        case box(done: Bool, at: Int)
    }

    public enum Style: Equatable, Hashable, Sendable {
        case bold, italic, strike, code, link(String)
    }

    /// Words in a style. `range` has the marks around them, `inner` doesn't.
    public struct Span: Equatable, Sendable {
        public var range: NSRange, inner: NSRange, style: Style
    }

    public internal(set) var rows: [Row] = []
    /// The styles, an outer one before those inside it.
    public internal(set) var spans: [Span] = []
    /// What isn't shown, top to bottom, not touching each other.
    public internal(set) var hidden: [NSRange] = []
    /// The soft line breaks, each shown as a space.
    public internal(set) var joins: [Int] = []
    /// The table being typed in: its cells' words show (`opening`). It's still one row.
    public internal(set) var table: PageTable?
    /// Its blocks can't be read one by one: a link defined in one is a link in all of them.
    var isTied = false
    /// Whether the items' numbers are asked for: each is counted from the first of its list.
    var isCounted = true

    public init(_ text: String) {
        var reader = PageReader(text)
        self = reader.read()
    }
    /// The same for a text shown as it's written, with every mark: nothing is drawn whole there, so pictures, alerts,
    /// diagrams and HTML are words and marks too. `hidden` is what's a mark. A table is still an object (`opening`).
    public init(written text: String) {
        var reader = PageReader(text, draws: false)
        self = reader.read()
    }
    init() {}

    /// The row `location` is in: the one it starts, between two.
    public func row(at location: Int) -> Int {
        let after = rows.firstIndex(past: { $0.range.location > location })
        return max(0, after - 1)
    }

    /// Whether the character at `location` isn't shown.
    public func isHidden(_ location: Int) -> Bool {
        let next = hidden.firstIndex(past: { NSMaxRange($0) > location })
        return next < hidden.count && hidden[next].location <= location
    }

    /// The hidden characters `location` is inside of or at an edge of.
    public func hidden(around location: Int) -> NSRange? {
        let first = hidden.firstIndex(past: { NSMaxRange($0) >= location })
        return first < hidden.count && hidden[first].location <= location ? hidden[first] : nil
    }
}

extension Array {
    /// The first index whose element is past a boundary `isAfter` tells, in an array sorted by it.
    func firstIndex(past isAfter: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if isAfter(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
