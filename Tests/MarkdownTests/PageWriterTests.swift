import Foundation
import Testing

@testable import Markdown

extension String {
    /// A test's text as it is in a file whose lines end with `lineBreak`.
    func ended(_ lineBreak: String) -> String { replacing("\n", with: lineBreak) }
    /// The text of such a file as a test has it. A line that ends another way shows as `␤`.
    func plain(_ lineBreak: String) -> String {
        lineBreak == "\n" ? self : replacing("\n", with: "␤").replacing(lineBreak, with: "\n")
    }
}

/// A text with its caret (or its selection's two ends) as `‸`, in a file whose lines end with `lineBreak`.
private struct Written: CustomStringConvertible {
    var text: String, selection: NSRange, typing: [PageMap.Style]?
    let lineBreak: String

    init(_ marked: String, _ lineBreak: String = "\n") {
        self.lineBreak = lineBreak
        let parts = marked.ended(lineBreak).components(separatedBy: "‸")
        text = parts.joined()
        selection = NSRange(location: parts[0].utf16.count, length: parts.count > 2 ? parts[1].utf16.count : 0)
    }

    var writer: PageWriter { PageWriter(text, PageMap(text)) }
    var caret: Int { selection.location }

    /// The edit made, or what the text view does itself with `else`.
    mutating func make(_ edit: PageWriter.Edit?, else words: String? = nil) {
        guard let edit = edit?.ended(lineBreak) else {
            guard let words else { return }
            text = (text as NSString).replacingCharacters(in: selection, with: words)
            selection = NSRange(location: caret + words.utf16.count, length: 0)
            typing = nil
            return
        }
        text = (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
        selection = edit.selection
        typing = edit.typing
    }

    var description: String {
        let string = text as NSString, end = NSMaxRange(selection)
        guard end <= string.length else { return "\(text) \(selection)" }
        let caret = selection.length == 0 ? "" : string.substring(with: selection) + "‸"
        return (string.substring(to: self.caret) + "‸" + caret + string.substring(from: end)).plain(lineBreak)
    }
}

/// Keys typed one after another, as on the page: each character by itself, ↩ ⇧↩ (`⏎`) ⌫ (`⌫`) ⇥ ⇤ and styles.
private func typed(_ keys: String, in marked: String, _ lineBreak: String) -> String {
    var page = Written(marked, lineBreak)
    for key in keys {
        let writer = page.writer, caret = page.caret
        switch key {
        case "↩": page.make(writer.newline(at: caret), else: lineBreak)
        case "⏎": page.make(writer.lineBreak(at: caret), else: lineBreak)
        case "⌫" where page.selection.length > 0: page.make(writer.delete(page.selection), else: "")
        case "⌫":
            if let edit = writer.backspace(at: caret) {
                page.make(edit)
            } else {
                let gone = (page.text as NSString).substring(to: caret).last.map { String($0).utf16.count } ?? 0
                page.selection = NSRange(location: caret - gone, length: gone)   // both of a "\r\n"
                page.make(nil, else: "")
            }
        case "⌦":
            if let edit = writer.deleteForward(at: caret) {
                page.make(edit)
            } else {
                let gone = (page.text as NSString).substring(from: caret).first.map { String($0).utf16.count } ?? 0
                page.selection = NSRange(location: caret, length: gone)
                page.make(nil, else: "")
            }
        case "⇥": page.make(writer.indent(page.selection, out: false))
        case "⇤": page.make(writer.indent(page.selection, out: true))
        case "ⓑ": page.make(writer.toggle(.bold, page.selection, typing: page.typing))
        case "ⓘ": page.make(writer.toggle(.italic, page.selection, typing: page.typing))
        case "ⓒ": page.make(writer.toggle(.code, page.selection, typing: page.typing))
        default: page.make(writer.type(String(key), at: caret, typing: page.typing), else: String(key))
        }
    }
    return page.description
}

@Test(
    arguments: [
        // A new paragraph, in the middle, at the end, above and below what's there.
        ("one‸ two", "↩", "one\n\n‸two"), ("one‸", "↩", "one\n\n‸"), ("one‸\n", "↩x", "one\n\nx‸\n"),
        ("one‸\n\ntwo", "↩x", "one\n\nx‸\n\ntwo"), ("a\n\n‸b", "↩", "a\n\n\n\n‸b"), ("‸b", "↩", "\n\n‸b"),
        ("# T‸\ntext", "↩x", "# T\n\nx‸\n\ntext"), ("# T‸itle", "↩", "# T\n\n‸itle"),
        ("a\n\n# ‸T", "↩", "a\n\n\n\n# ‸T"),
        ("# T ‸##", "↩x", "# T ##\n\nx‸"), ("T‸\n===\n\na", "↩x", "T\n===\n\nx‸\n\na"),
        ("a **b‸c** d", "↩", "a **b**\n\n‸**c** d"), ("a **b‸c** d", "↩x", "a **b**\n\n**x‸c** d"),
        ("**b‸** d", "↩", "**b**\n\n‸d"),
        // A line break inside a paragraph.
        ("one‸ two", "⏎", "one\\\n‸two"), ("- a‸", "⏎b", "- a\\\n  b‸"),
        ("- **a\\\n  ‸b**", "↩", "- **a**\n- ‸**b**"), ("a‸\\\nb", "↩", "a\n\n‸b"), ("a‸", "⏎", "a\\\n‸"),
        ("a‸\nb", "⏎", "a\\\n‸b"), ("a‸\n- b", "⏎c", "a\\\nc‸\n\n- b"), ("- a‸\n  - c", "⏎b", "- a\\\n  b‸\n  - c"),
        ("**a‸**\nb", "⏎", "**a**\\\n‸b"),
        ("a‸\n\nc", "⏎b", "a\\\nb‸\n\nc"), ("- a‸\n\nc", "⏎↩b", "- a\n- b‸\n\nc"), ("`a‸b`", "⏎", "`a`\\\n‸`b`"),
        ("**a‸** c", "⏎b", "**a**\\\n**b‸**c"), ("**a‸c**", "⏎b", "**a\\\nb‸c**"),
        // Lists go on, and end on an empty item.
        ("- a‸", "↩b", "- a\n- b‸"), ("- a‸\n- c", "↩b", "- a\n- b‸\n- c"), ("9. a‸", "↩b", "9. a\n10. b‸"),
        ("- [x] a‸", "↩b", "- [x] a\n- [ ] b‸"), ("- a‸b", "↩", "- a\n- ‸b"), ("- ‸a", "↩", "- \n- ‸a"),
        ("- a‸", "↩↩", "- a\n\n‸"), ("- a‸\n- c", "↩↩x", "- a\n\nx‸\n\n- c"), ("- a\n  - b‸", "↩↩", "- a\n  - b\n- ‸"),
        ("- a\n  - b‸", "↩↩↩", "- a\n  - b\n\n‸"), ("> - a‸", "↩↩", "> - a\n>\n> ‸"), ("- ‸", "↩", "‸"),
        // The comment a line ends with (a task's id) stays with its first words.
        ("- [ ] a‸ <!-- k:1 -->\n- [ ] c", "↩b", "- [ ] a <!-- k:1 -->\n- [ ] b‸\n- [ ] c"),
        ("- [x] a‸b <!-- k:1 -->", "↩", "- [x] a <!-- k:1 -->\n- [ ] ‸b"),
        ("- [ ] ‸a <!-- k:1 -->", "↩", "- [ ] \n- [ ] ‸a <!-- k:1 -->"),
        ("- [ ] ‸ <!-- k:1 -->", "↩b", "b‸"), ("a‸ <!-- x -->", "↩b", "a <!-- x -->\n\nb‸"),
        ("- **‸a** <!-- k:1 -->", "↩", "- \n- ‸**a** <!-- k:1 -->"),
        ("- [ ] a‸b <!-- k:1 -->", "⏎", "- [ ] a <!-- k:1 -->\n- [ ] ‸b"),
        // Quotes too.
        ("> a‸", "↩b", "> a\n>\n> b‸"), ("> a‸", "↩↩b", "> a\n\nb‸"), ("> a‸\n\nc", "↩↩b", "> a\n\nb‸\n\nc"),
        // Code keeps its indent; Return on an empty last line leaves it.
        ("```\n  a‸\n```", "↩b", "```\n  a\n  b‸\n```"), ("```\na‸\n```", "↩↩b", "```\na\n```\n\nb‸"),
        ("- x\n\n  ```\n  a‸\n  ```", "↩", "- x\n\n  ```\n  a\n  ‸\n  ```"), ("---‸", "↩x", "---\n\nx‸")
    ], ["\n", "\r\n"])
func returnStartsWhatComesNext(row: (before: String, keys: String, after: String), lineBreak: String) {
    #expect(typed(row.keys, in: row.before, lineBreak) == row.after)
}

/// Each space in the words used to more than double Return's time: these 16 took it 8 seconds.
@Test(arguments: ["\n", "\r\n"]) func returnTakesNoTimeAfterARunOfSpaces(lineBreak: String) {
    let line = "let a = 1" + String(repeating: " ", count: 16)
    let took = ContinuousClock().measure {
        #expect(typed("↩", in: line + "// one ‸two", lineBreak) == line + "// one\n\n‸two")
    }
    #expect(took < .seconds(2))
}

@Test(
    arguments: [
        ("‸", "# T", "# T‸"), ("‸one\ntwo", "## ", "## ‸one two"), ("‸", "- a", "- a‸"), ("‸", "[] a", "- [ ] a‸"),
        ("‸", "- [] a", "- [ ] a‸"), ("‸", "[x] a", "- [x] a‸"), ("‸", "```a", "```\na‸\n```"),
        ("a\n\n‸", "---b", "a\n\n---\n\nb‸"),
        ("‸", "> a", "> a‸"), ("‸a", " ", "‸a"), ("a ‸", "- b", "a - b‸"),
        // What's typed at the end of bold words is bold, a space and all; after the marks typed by hand it isn't.
        ("**b‸**", "c", "**bc‸**"), ("**b‸**", " ", "**b** ‸"), ("**b‸**", " c", "**b c‸**"),
        ("**b‸** d", " c", "**b c‸** d"),
        ("_**b‸**_", " c", "_**b c‸**_"), ("‸", "a **b** c", "a **b** c‸"), ("`a‸`", " b", "`a b‸`"),
        ("[a‸](u)", " b", "[a b‸](u)"), ("- [ ] a‸ <!-- k:1 -->", "b c", "- [ ] ab c‸ <!-- k:1 -->"),
        ("- [ ] **a‸** <!-- k:1 -->", " b", "- [ ] **a b‸** <!-- k:1 -->"),
        // A style with nothing selected is for what's typed next.
        ("a ‸", "ⓑb c", "a **b c‸**"), ("a ‸_b_", "c", "a c‸*b*"), ("a ‸", "ⓑⓘb", "a **_b‸_**"),
        ("**b‸**", "ⓑ c", "**b** c‸"), ("a ‸", "ⓑⓑb", "a b‸"),
        ("a ‸", "ⓒb", "a `b‸`"), ("‸**b**", "c", "**c‸b**"), ("`a`‸", " b", "`a` b‸")
    ], ["\n", "\r\n"])
func typingMeansWhatItLooksLike(row: (before: String, keys: String, after: String), lineBreak: String) {
    #expect(typed(row.keys, in: row.before, lineBreak) == row.after)
}

@Test(
    arguments: [
        // At a paragraph's start: its marks go first, then it joins the one above.
        ("- a\n- ‸b", "⌫", "- a\n\n‸b"), ("- a\n- ‸b\n- c", "⌫", "- a\n\n‸b\n\n- c"), ("- a\n  - ‸b", "⌫", "- a\n- ‸b"),
        ("# ‸T", "⌫", "‸T"), ("# ‸T\nx", "⌫", "‸T\n\nx"), ("> ‸a", "⌫", "‸a"), ("> a\n>\n> ‸b", "⌫", "> a\n\n‸b"),
        ("a\n\n‸b", "⌫", "a‸b"), ("a\n\n‸\n\nb", "⌫", "a‸\n\nb"), ("a\n\n\n\n‸b", "⌫", "a\n\n‸b"), ("‸a", "⌫", "‸a"),
        ("# T\n\n‸a\nb", "⌫", "# T‸a b"), ("**a**\n\n‸**b**", "⌫", "**a‸b**"), ("T\n===\n\n‸a", "⌫", "T‸a\n==="),
        ("a\n\n---\n\n‸b", "⌫", "a\n\n‸b"),
        // Of two comments the first one's is left, and one alone stays with its words.
        ("- a <!-- k:1 -->\n\n‸b <!-- k:2 -->", "⌫", "- a‸b <!-- k:1 -->"),
        ("a\n\n‸b <!-- k:2 -->", "⌫", "a‸b <!-- k:2 -->"), ("a‸ <!-- k:1 -->\n\nb", "⌦", "a‸b <!-- k:1 -->"),
        ("- [ ] ‸b <!-- k:2 -->", "⌫", "‸b <!-- k:2 -->"), ("- [ ] b‸ <!-- k:2 -->", "⌫", "- [ ] ‸ <!-- k:2 -->"),
        ("a\n\nb‸ <!-- x -->", "⌫", "a\n\n‸"), ("- b‸ <!-- x -->", "⌫", "- ‸"),
        ("- [ ] a‸ <!-- k:1 -->\n\nb\\\nc", "⌦", "- [ ] a‸b c <!-- k:1 -->"),
        ("- a‸b <!-- k:1 -->\n- c\n- d‸e <!-- k:2 -->", "⌫", "- a‸e <!-- k:1 -->"),
        ("a\\\n‸b", "⌫", "a‸b"), ("- [ ] ‸a", "⌫", "‸a"), ("```\na\n```\n\n‸", "⌫", "```\na‸\n```"),
        ("a\n\n```\n‸\n```", "⌫", "a\n\n‸"),
        ("- a\n\n  ```\n  b\n  ‸c\n  ```", "⌫", "- a\n\n  ```\n  b‸c\n  ```"),
        ("```\na‸\nb\n```", "⌦⌦", "```\na‸\n```"),
        ("```\na‸\n```", "⌦", "```\na‸\n```"),
        // Inside: marks go with the last of their words.
        ("a **b‸**", "⌫", "a ‸"), ("a **bc‸**", "⌫", "a **b‸**"), ("a **b c‸** d", "⌫", "a **b** ‸ d"),
        ("a **b c‸** d", "⌫e", "a **b e‸** d"), ("a‸ **b**", "⌫", "‸ **b**"), (#"a\*‸b"#, "⌫", "a‸b"),
        ("a\n  ‸b", "⌫", "a‸b"),
        ("a‸\n\nb", "⌦", "a‸b"), ("a‸\\\nb", "⌦", "a‸b"), ("**a‸\\\n  b** c", "⌦", "**a‸b** c"),
        ("a‸ **b**", "⌦⌦c", "ac‸"), ("a‸\n\n- b", "⌦", "a‸b"),
        ("_a\\\nb‸_ c", "⌫", "_a_\\\n‸ c"),
        // A selection.
        ("a **b‸c** d‸e", "⌫", "a **b‸**e"), ("a‸b\n\nc‸d", "⌫", "a‸d"), ("a **‸b‸** c", "⌫", "a ‸ c"),
        ("‸# T\n\na\n‸", "⌫", "‸"), ("- a‸b\n- c\n- d‸e", "⌫", "- a‸e"), ("a\n\n‸b\n\n‸c", "⌫", "a\n\n‸\n\nc"),
        ("a‸b\n\n```\nc\nd‸e\n```", "⌫", "a‸\n\n```\ne\n```"), ("```\na‸b\nc\n```\n\nd‸e", "⌫", "```\na‸\n```\n\ne"),
        ("a‸b\n\n```\nc\n```\n\nd‸e", "⌫", "a‸e"), ("a\n\n‸| x |\n|---|\n‸\nb", "⌫", "a\n\n‸b"),
        // A part of what's drawn, while it's open as its Markdown; and all of it.
        ("a\n\n<p>b ‸c ‸d</p>\n\ne", "⌫", "a\n\n<p>b ‸d</p>\n\ne"), ("$$\nx = ‸1 + ‸2\n$$", "⌫", "$$\nx = ‸2\n$$"),
        ("```mermaid\ngraph TD\n‸A --> B‸\n```", "⌫C", "```mermaid\ngraph TD\nC‸\n```"),
        ("a\n\n‸<p>b</p>‸\n\nc", "⌫", "a\n\n‸c")
    ], ["\n", "\r\n"])
func deletingLeavesWholeMarks(row: (before: String, keys: String, after: String), lineBreak: String) {
    #expect(typed(row.keys, in: row.before, lineBreak) == row.after)
}

@Test(
    arguments: [
        ("- a\n- ‸b", "⇥", "- a\n  - ‸b"), ("1. a\n2. ‸b", "⇥", "1. a\n   1. ‸b"), ("- a\n  - ‸b", "⇤", "- a\n- ‸b"),
        ("- ‸a", "⇥", "- ‸a"), ("- ‸a", "⇤", "- ‸a"), ("- a\n- ‸b\n  - c\n- d", "⇥", "- a\n  - ‸b\n    - c\n- d"),
        ("- a\n- ‸b\n- c‸", "⇥", "- a\n  - ‸b\n  - c‸"), ("> - a\n> - ‸b", "⇥", "> - a\n>   - ‸b"), ("a‸", "⇥", "a‸"),
        ("- [ ] a\n- [ ] ‸b", "⇥", "- [ ] a\n  - [ ] ‸b"), ("- a\n  - x\n- ‸b", "⇥", "- a\n  - x\n  - ‸b"),
        // Styles on a selection, and off it.
        ("one ‸two‸", "ⓑ", "one **‸two‸**"), ("one **‸two‸**", "ⓑ", "one ‸two‸"),
        ("‸one\n\n- two‸", "ⓑ", "**‸one**\n\n- **two‸**"),
        ("‸a **b** c‸", "ⓑ", "**‸a b c‸**"), ("a‸ b ‸c", "ⓑ", "a ‸**b‸** c"), ("‸a*b‸", "ⓒ", "`‸a*b‸`")
    ], ["\n", "\r\n"])
func tabAndStylesActOnTheSelection(row: (before: String, keys: String, after: String), lineBreak: String) {
    let after = row.after
    // Two carets in one place are written either side of a mark: only the text and what's selected matter.
    let made = typed(row.keys, in: row.before, lineBreak)
    #expect(made.replacing("‸", with: "") == after.replacing("‸", with: ""), "\(made)")
    if !after.contains("*"), !after.contains("`") { #expect(made == after) }
}

/// → and ← over a text: the places a caret stands, one for each character shown.
@Test(
    arguments: [
        ("a **b** c", "‸a‸ ‸**b‸** ‸c‸"), ("# T\n\na", "# ‸T‸\n\n‸a‸"), ("- a\n- b\n", "- ‸a‸\n- ‸b‸\n"),
        ("a\n  b", "‸a‸\n‸  b‸"),
        ("```\na\n```\n\nb", "```\n‸a‸\n```\n\n‸b‸"), ("a\n\n\n\nb", "‸a‸\n\n‸\n\n‸b‸"), ("😀**b**", "‸😀‸**b‸**"),
        ("a\n\n---\n\nb", "‸a‸\n\n‸---\n\n‸b‸")
    ])
func theCaretStandsWhereWordsShow(text: String, places: String) {
    let writer = PageWriter(text, PageMap(text)), string = text as NSString
    var stops = [writer.settled(0)]
    while let last = stops.last, last < string.length {
        let next = writer.settled(NSMaxRange(string.rangeOfComposedCharacterSequence(at: last)), from: last)
        guard next > last else { break }
        stops.append(next)
    }
    let marked = NSMutableString(string: text)
    for stop in stops.reversed() { marked.insert("‸", at: stop) }
    #expect(marked as String == places)
    var back = [stops.last ?? 0]
    while let last = back.last, last > 0 {
        let next = writer.settled(string.rangeOfComposedCharacterSequence(at: last - 1).location, from: last)
        guard next < last else { break }
        back.append(next)
    }
    #expect(back.reversed() == stops)
}

/// What's copied from a page is Markdown by itself.
@Test(
    arguments: [
        ("a **b‸c** d‸e", "**c** d"), ("‸- a\n- b‸c", "- a\n- b"), ("a‸b\n\nc‸d", "b\n\nc"), ("‸# T‸", "T"),
        ("‸- [ ] a <!-- k:1 -->\n- [ ] b <!-- k:2 -->\n- [ ] c‸ <!-- k:3 -->", "- [ ] a\n- [ ] b\n- [ ] c")
    ], ["\n", "\r\n"])
func aCopyIsMarkdownByItself(row: (marked: String, copy: String), lineBreak: String) {
    let page = Written(row.marked, lineBreak)
    #expect(page.writer.markdown(page.selection).plain(lineBreak) == row.copy)
}

/// No key leaves marks showing, nor loses or adds a letter but its own: any keys anywhere in a page.
@Test(arguments: [11, 12, 13], ["\n", "\r\n"]) func anyKeyLeavesAPage(seed: UInt64, lineBreak: String) {
    let start = """
        # Plan

        Ships on **March 14** in _the `app`_, see [the **canvas**](u).
        Second line.

        - one <!-- k:1 -->
        - **two** <!-- k:2 -->
          - three

        > quote

        ```
        code
        ```

        1. first
        2. second

        End

        """
    func letters(_ text: String) -> [Character] {
        let text = text.ended(lineBreak)
        let map = PageMap(text)
        return map.rows.flatMap { shown($0, map, text as NSString) }.filter { !$0.isWhitespace && $0 != "." }
    }
    var random = Seeded(state: seed)
    for _ in 0..<40 {
        var page = Written("‸" + start)
        for _ in 0..<12 {
            let to = page.writer.settled(Int.random(in: 0...page.text.utf16.count, using: &random))
            page.selection = NSRange(location: to, length: 0)
            let marked = page.description, before = letters(page.text)
            let key = "↩⏎⌫⌦⇥⇤x .".randomElement(using: &random) ?? "x"
            page = Written(typed(String(key), in: marked, lineBreak))
            let change = letters(page.text).difference(from: before)
            #expect(change.insertions.count == (key == "x" ? 1 : 0), "\(marked) + \(key) = \(page.text)")
            #expect(change.removals.count <= ("⌫⌦".contains(key) ? 1 : 0), "\(marked) + \(key) = \(page.text)")
            if change.insertions.count > 1 || change.removals.count > 1 { return }
        }
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}
