import Foundation

/// A paragraph's words cut where their styles change, to be edited and written back as Markdown. The words are the
/// text's own (its backslashes and line breaks too), and each style keeps the marks it had, so what isn't touched comes
/// back as it was. `written` puts the marks where Markdown takes them: not next to a space inside them, never crossed.
struct PageRuns {
    struct Run {
        var words: String
        /// The styles, by their number in `marks`.
        var styles: Set<Int>
        var length: Int { words.utf16.count }
    }
    struct Marks {
        var style: PageMap.Style, open: String, close: String
        /// Where its words are in the text; nil for a style put on since.
        var inner: NSRange?
    }

    var runs: [Run] = [], marks: [Marks] = []
    /// Where each run started in the text.
    private var places: [NSRange] = []

    init() {}

    init(_ text: NSString, _ map: PageMap, _ range: NSRange) {
        let spans = map.spans.filter { span in
            span.range != span.inner && span.range.location >= range.location
                && NSMaxRange(span.range) <= NSMaxRange(range)
        }
        marks = spans.map { span in
            let open = NSRange(location: span.range.location, length: span.inner.location - span.range.location)
            let close = NSRange(
                location: NSMaxRange(span.inner), length: NSMaxRange(span.range) - NSMaxRange(span.inner))
            return Marks(
                style: span.style, open: text.substring(with: open), close: text.substring(with: close),
                inner: span.inner)
        }
        let edges = spans.flatMap { [$0.range.location, $0.inner.location, NSMaxRange($0.inner), NSMaxRange($0.range)] }
        let cuts = Set(edges + [range.location, NSMaxRange(range)]).sorted()
        for (from, to) in zip(cuts, cuts.dropFirst()) {
            let part = NSRange(location: from, length: to - from)
            let around = spans.indices.filter { NSIntersectionRange(spans[$0].range, part).length > 0 }
            guard around.allSatisfy({ NSIntersectionRange(spans[$0].inner, part) == part }) else { continue }   // marks
            runs.append(Run(words: text.substring(with: part), styles: Set(around)))
            places.append(part)
        }
    }

    var length: Int { runs.reduce(0) { $0 + $1.length } }

    /// How many of the words' characters are before `location` in the text.
    func offset(of location: Int) -> Int {
        var count = 0
        for place in places {
            if location <= place.location { return count }
            if location <= NSMaxRange(place) { return count + location - place.location }
            count += place.length
        }
        return count
    }

    /// The styles typing at `location` in the text has: those of the character before it, unless their marks are
    /// between the two.
    func styles(at location: Int) -> Set<Int> {
        Set(
            marks.indices.filter { id in
                marks[id].inner.map { $0.location < location && location <= NSMaxRange($0) } ?? false
            })
    }

    /// The styles of the words' character before `offset`, and whether it's a space.
    func before(_ offset: Int) -> (styles: Set<Int>, isSpace: Bool) {
        var count = 0
        for run in runs where run.length > 0 {
            if offset > count, offset <= count + run.length {
                let unit = (run.words as NSString).character(at: offset - count - 1)
                return (run.styles, [9, 10, 32].contains(unit))
            }
            count += run.length
        }
        return ([], false)
    }

    // MARK: Changes

    /// Cuts the runs at `offset`, and returns the index of the first run after it.
    mutating func cut(at offset: Int) -> Int {
        var count = 0
        for index in runs.indices {
            if offset <= count { return index }
            let run = runs[index]
            if offset < count + run.length {
                let words = run.words as NSString
                runs[index].words = words.substring(to: offset - count)
                runs.insert(Run(words: words.substring(from: offset - count), styles: run.styles), at: index + 1)
                return index + 1
            }
            count += run.length
        }
        return runs.count
    }

    mutating func remove(_ range: NSRange) {
        let first = cut(at: range.location), last = cut(at: NSMaxRange(range))
        runs.removeSubrange(first..<max(first, last))
    }

    mutating func insert(_ words: String, at offset: Int, _ styles: Set<Int>) {
        let index = cut(at: offset)
        runs.insert(Run(words: words, styles: styles), at: index)
    }

    /// The runs before and after `offset`, without the spaces or the line break around it.
    func split(at offset: Int) -> (PageRuns, PageRuns) {
        var before = self, after = self
        let index = before.cut(at: offset)
        after.runs = Array(before.runs[index...])
        before.runs = Array(before.runs[..<index])
        while let last = before.runs.last, last.words.isEmpty || last.words.contains(Self.spacesAtEnd) {
            before.runs.removeLast()
            let trimmed = last.words.replacing(Self.spacesAtEnd, with: "")
            if !trimmed.isEmpty { before.runs.append(Run(words: trimmed, styles: last.styles)) }
        }
        while let first = after.runs.first, first.words.isEmpty || first.words.contains(Self.spacesAtStart) {
            after.runs.removeFirst()
            let trimmed = first.words.replacing(Self.spacesAtStart, with: "")
            if !trimmed.isEmpty { after.runs.insert(Run(words: trimmed, styles: first.styles), at: 0) }
        }
        return (before, after)
    }

    /// Spaces and line breaks, each with what its next line starts with. `++` gives none of them back: else a run of
    /// spaces inside the words is tried split in every way, and 20 of them take minutes.
    fileprivate static var spacesAtEnd: Regex<Substring> { /(?:\\?(?:\r\n|\n)[ \t>]*|[ \t]+)++$/ }
    fileprivate static var spacesAtStart: Regex<Substring> { /^(?:\\?(?:\r\n|\n)[ \t>]*|[ \t]+)+/ }

    mutating func append(_ other: PageRuns) {
        let shift = marks.count
        marks += other.marks
        runs += other.runs.map { Run(words: $0.words, styles: Set($0.styles.map { $0 + shift })) }
    }

    /// The number of a new style.
    mutating func add(_ style: PageMap.Style) -> Int {
        let (open, close): (String, String) =
            switch style {
            case .bold: ("**", "**")
            case .italic: ("_", "_")
            case .strike: ("~~", "~~")
            case .code: ("`", "`")
            case .link(let address): ("[", "](\(Self.written(address: address)))")
            }
        marks.append(Marks(style: style, open: open, close: close))
        return marks.count - 1
    }

    /// An address as a link's: in `<>` when it has a space or a parenthesis that would end it.
    static func written(address: String) -> String {
        address.contains { " ()".contains($0) } ? "<\(address)>" : address
    }

    func has(_ style: PageMap.Style, in run: Run) -> Bool { run.styles.contains { marks[$0].style.isLike(style) } }

    /// Puts `style` on the words in `range`, or takes it off.
    mutating func set(_ style: PageMap.Style, _ isOn: Bool, in range: NSRange) {
        let first = cut(at: range.location), last = cut(at: NSMaxRange(range))
        guard first < last else { return }
        let new = isOn ? add(style) : nil
        for index in first..<last {
            let code = runs[index].styles.contains { marks[$0].style == .code }
            runs[index].styles = runs[index].styles.filter { !marks[$0].style.isLike(style) }
            if let new { runs[index].styles.insert(new) }
            // Between the marks of code a backslash is a backslash, and outside them a star is a mark.
            if style == .code, isOn != code {
                runs[index].words = isOn ? runs[index].words.plain : runs[index].words.escaped
            }
        }
    }

    // MARK: Writing

    /// The Markdown, and where `caret` (counted in the words) is in it: right after the character before it, so what's
    /// typed there has that character's styles. A mark in the middle of a word can be one Markdown doesn't take there
    /// (`(a**)b**`): then its style goes on the whole word.
    func written(caret: Int = 0) -> (text: String, caret: Int) {
        let exact = marked(caret: caret)
        guard !reads(exact.text) else { return exact }
        var whole = self
        whole.widen()
        let wide = whole.marked(caret: caret)
        return whole.reads(wide.text) ? wide : exact
    }

    private func marked(caret: Int) -> (text: String, caret: Int) {
        var runs = joinedStyles()
        // A style on spaces alone is none, but one style goes on over the spaces between its words.
        let isSpace = runs.map { $0.words.replacing(Self.spacesAtStart, with: "").isEmpty }
        for index in runs.indices where isSpace[index] {
            let next = (index..<runs.count).first { !isSpace[$0] }.map { runs[$0].styles } ?? []
            let whole = runs[index].styles.filter { marks[$0].style.isWhole }
            runs[index].styles = (index > 0 ? runs[index - 1].styles : []).intersection(next).union(whole)
        }
        var writer = RunWriter(marks: fitting(runs), caret: caret)
        for (index, run) in runs.enumerated() {
            writer.write(run) { id in runs[index...].prefix { $0.styles.contains(id) }.count }
        }
        writer.close(to: 0)
        return (String(writer.out), writer.place)
    }

    /// Whether `text`, read as Markdown, is these words in these styles.
    private func reads(_ text: String) -> Bool {
        // On one line and after a word: a paragraph is what's read, not a list or a quote its line starts with.
        let line = "x " + text.replacing(/\n[ >]*/) { String(repeating: " ", count: $0.output.count) }
        let string = line as NSString
        let read = PageRuns(string, PageMap(line), NSRange(location: 2, length: string.length - 2))
        func letters(_ runs: PageRuns) -> [String] {
            runs.runs.flatMap { run in
                let styles = run.styles.map { "\(runs.marks[$0].style.name)" }.sorted().joined()
                return run.words.filter { !$0.isWhitespace && $0 != ">" }.map { "\($0)\(styles)" }
            }
        }
        return letters(read) == letters(self)
    }

    /// Puts each style that's on part of a word on all of it.
    private mutating func widen() {
        var edges: [Int] = [], count = 0, wasSpace = true
        for letter in runs.map(\.words).joined() {
            if letter.isWhitespace != wasSpace { edges.append(count) }
            wasSpace = letter.isWhitespace
            count += letter.utf16.count
        }
        for (from, to) in zip(edges, edges.dropFirst() + [count]) {
            let first = cut(at: from), last = max(first, cut(at: to))
            let found = runs[first..<last].flatMap(\.styles).filter { !marks[$0].style.isWhole }.sorted()
            // One of each: bold on two parts of the word is bold once on the whole of it.
            let styles = Dictionary(found.map { (marks[$0].style.name, $0) }, uniquingKeysWith: min).values
            for index in first..<last {
                runs[index].styles = runs[index].styles.filter { marks[$0].style.isWhole }.union(styles)
            }
        }
    }

    /// The runs with neighbours in the same style sharing one number, so they are written as one.
    private func joinedStyles() -> [Run] {
        var runs = runs.filter { $0.length > 0 }
        for index in runs.indices.dropFirst() {
            for id in runs[index].styles {
                let same = runs[index - 1].styles.first { $0 != id && marks[$0].style == marks[id].style }
                guard let same else { continue }
                for later in index..<runs.count where runs[later].styles.remove(id) != nil {
                    runs[later].styles.insert(same)
                }
            }
        }
        return runs
    }

    /// The marks, with `_` a `*` where it touches a word: `_` inside a word is only a character.
    private func fitting(_ runs: [Run]) -> [Marks] {
        var marks = marks
        for id in marks.indices where marks[id].open.hasPrefix("_") {
            guard let first = runs.firstIndex(where: { $0.styles.contains(id) }),
                let last = runs.lastIndex(where: { $0.styles.contains(id) })
            else { continue }
            let before = first > 0 ? runs[first - 1].words.last : nil
            let after = last + 1 < runs.count ? runs[last + 1].words.first : nil
            guard [before, after].contains(where: { $0?.isWordly == true }) else { continue }
            marks[id].open = String(repeating: "*", count: marks[id].open.count)
            marks[id].close = marks[id].open
        }
        return marks
    }
}

/// Writes runs as Markdown, opening and closing their marks.
private struct RunWriter {
    let marks: [PageRuns.Marks], caret: Int
    let out = NSMutableString()
    var place = 0
    private var open: [Int] = [], count = 0

    init(marks: [PageRuns.Marks], caret: Int) {
        self.marks = marks
        self.caret = caret
    }

    /// `reaching`: how many runs on from here a style goes, so the one that goes further is opened first.
    mutating func write(_ run: PageRuns.Run, reaching: (Int) -> Int) {
        var kept = open.prefix { run.styles.contains($0) }
        // Code is always innermost: a mark inside it would be only a character.
        if kept.count < run.styles.count, let code = kept.firstIndex(where: { marks[$0].style == .code }) {
            kept = kept[..<code]
        }
        close(to: kept.count)
        var words = Substring(run.words)
        let new = run.styles.subtracting(open).sorted { a, b in
            let codes = (marks[a].style == .code, marks[b].style == .code)
            if codes.0 != codes.1 { return codes.1 }
            return (reaching(a), b) > (reaching(b), a)
        }
        if new.contains(where: { !marks[$0].style.isWhole }) {   // the marks open at a word, not at a space
            let gap = words.prefixMatch(of: PageRuns.spacesAtStart)?.output ?? ""
            add(gap)
            words = words[gap.endIndex...]
            if words.isEmpty { return }
        }
        for id in new {
            out.append(marks[id].open)
            open.append(id)
        }
        add(words)
    }

    /// Closes the marks past the first `depth`, before the spaces they would end with.
    mutating func close(to depth: Int) {
        while open.count > depth {
            let mark = marks[open.removeLast()]
            var end = out.length
            if !mark.style.isWhole, let gap = String(out).firstMatch(of: PageRuns.spacesAtEnd)?.output {
                end -= gap.utf16.count
            }
            out.insert(mark.close, at: end)
            if place > end { place += mark.close.utf16.count }
        }
    }

    private mutating func add(_ words: Substring) {
        let start = out.length, length = words.utf16.count
        out.append(String(words))
        if caret > count, caret <= count + length { place = start + caret - count }
        count += length
    }
}

extension Character {
    /// A letter or a digit: what a mark can't tell itself from a word next to.
    var isWordly: Bool { isLetter || isNumber }
}

extension String {
    /// The words with their backslashes taken out, but for one before a bar, which keeps it from ending a table's cell;
    /// and with a backslash before each character that could be a mark.
    var plain: String { replacing(/\\([!-\/:-@\[-`{}~])/) { String($0.1) } }
    var escaped: String { replacing(/[\\*_`~\[\]<]/) { "\\" + $0.output } }
}

extension PageMap.Style {
    var name: String {
        switch self {
        case .bold: "b"
        case .italic: "i"
        case .strike: "s"
        case .code: "c"
        case .link: "l"
        }
    }

    /// The same style, whatever address a link goes to.
    func isLike(_ other: PageMap.Style) -> Bool {
        name == other.name
    }
}
