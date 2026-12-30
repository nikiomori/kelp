import Foundation
import Testing

@testable import Markdown

/// A row's words as they show, without what's hidden.
func shown(_ row: PageMap.Row, _ map: PageMap, _ text: NSString) -> String {
    var shown: [unichar] = []
    for at in row.text.location..<NSMaxRange(row.text) where !map.hidden.contains(where: { NSLocationInRange(at, $0) })
    {
        shown.append(map.joins.contains(at) ? 32 : text.character(at: at))
    }
    return String(utf16CodeUnits: shown, count: shown.count)
}

/// The page a text makes, a row to a line: what stands before its words, then the words that show.
func page(_ md: String) -> [String] {
    let map = PageMap(md), text = md as NSString
    return map.rows.map { row in
        let words = shown(row, map, text)
        let kind =
            switch row.kind {
            case .text: ""
            case .heading(let level): String(repeating: "#", count: level) + " "
            case .rule: "rule "
            case .code(let first, let last): "code" + (first ? "^" : "") + (last ? "$" : "") + " "
            case .object(let object): "\(object) "
            case .source: "source "
            }
        let marker =
            switch row.marker {
            case .bullet: "• "
            case .number(let number): "\(number). "
            case .box(let done, _): done ? "☑ " : "☐ "
            case nil: ""
            }
        return String(repeating: "  ", count: max(0, row.depth - 1)) + String(repeating: "│", count: row.quote) + marker
            + (row.continues ? "↳" : "") + kind + words
    }
}

@Test(
    arguments: [
        // Marks aren't shown; the blank line between two blocks isn't either.
        ("# Plan\n\nThe **new** one.\n", ["# Plan", "The new one."]),
        ("## Closed ##\nText\n", ["## Closed", "Text"]), ("Under\n===\n\nx", ["# Under", "x"]),
        // What's right under an underlined heading isn't the heading's, nor what follows code that isn't closed yet.
        ("Under\n===\nx\ny", ["# Under", "x y"]), ("> a\n> ---\nb", ["│## a", "b"]),
        ("a\n---\n---\nb", ["## a", "rule ---", "b"]), ("a\nb\n---\n- c", ["## a\nb", "• c"]),
        ("- a\n\n  ```\n  x\n\nb\nc", ["• a", "code^ x", "code$ ", "b c"]), ("> ```\n> x\nb", ["│code^$ x", "b"]),
        // A return alone doesn't end a line, as it does for cmark: it's a program's progress, say, copied from a terminal.
        ("```\n1%\r2%\r3%\r4%\n```\n\n```\nx\n```", ["code^$ 1%\r2%\r3%\r4%", "code^$ x"]),
        // A paragraph wrapped by hand is one, its line breaks spaces.
        ("one\ntwo\n  three\n", ["one two three"]), ("one\r\ntwo\r\n\r\nthree\r\n", ["one two", "three"]),
        ("one\\\ntwo  \nthree", ["one", "↳two", "↳three"]),
        // Links' definitions and footnotes are lines of their own.
        ("a [b][c]\n\n[c]: d", ["a b", "source [c]: d"]),
        (
            "a\n\n[c]: d.e\n[^1]: Some words\n[^2]: More",
            ["a", "source [c]: d.e", "source [^1]: Some words", "source [^2]: More"]
        ),
        ("[Note]: some words", ["[Note]: some words"]),
        // Every second blank line is an empty paragraph to type on.
        ("", [""]), ("\n", [""]), ("a\n\n", ["a", ""]), ("a\n\n\n", ["a", ""]), ("a\n\n\nb", ["a", "b"]),
        ("a\n\n\n\nb", ["a", "", "b"]), ("\n\nb", ["", "b"]), ("\nb", ["b"]), ("a\n\n\n\n\n\nb", ["a", "", "", "b"]),
        // Lists.
        ("- a\n- b\n  - c\n    d\n\n1. x\n2. y", ["• a", "• b", "  • c d", "1. x", "2. y"]),
        ("3) x\n\n4) y\n\n   more", ["3. x", "4. y", "more"]), ("- [x] a\n- [ ] b\n- [ ] \n", ["☑ a", "☐ b", "☐ "]),
        ("- \n- b", ["• ", "• b"]), ("a\n\n- ", ["a", "• "]), ("- # T\n", ["• # T"]),
        // A line break made, its new line still without words.
        ("a\\\n", ["a", "↳"]), ("a\\\n\n\nb", ["a", "↳", "b"]), ("a\\\n\nb", ["a\\", "b"]), ("a\\", ["a\\"]),
        // An item without words yet, under another: not the line that makes a heading of it.
        ("- a\n  - ", ["• a", "  • "]), ("1. a\n   1. \n   2. b", ["1. a", "  1. ", "  2. b"]),
        ("- \n  - b", ["• ", "  • b"]),
        // The comment a paragraph ends with isn't shown (a task's id), and doesn't make it something drawn.
        ("- [ ] a <!-- k:1 -->\n- [x] **b** `c`<!-- k:2 at:3 -->\n", ["☐ a", "☑ b c"]),
        ("a\nb <!-- x -->\n\nc", ["a b", "c"]), ("- [ ] <!-- k:1 -->", ["☐ "]), ("é <!-- x --> ", ["é"]),
        ("- [ ] a  <!-- k:1 -->", ["☐ a "]),
        ("a <!-- x --> b", ["page a <!-- x --> b"]), ("`<!-- x -->`", ["<!-- x -->"]),
        ("<b>a</b> <!-- x -->", ["page <b>a</b> <!-- x -->"]),
        ("a\n- ", ["a", "• "]), ("a\n-", ["## a"]), ("- [ ] a\n  - [ ] ", ["☐ a", "  ☐ "]),
        // Quotes.
        ("> a\n> b\n>\n> c", ["│a b", "│c"]), ("> - a\n> - b", ["│• a", "│• b"]), ("> a\n>\n> ", ["│a", "│"]),
        ("> a\nlazy", ["│a lazy"]), ("> ", ["│"]), (">> a", ["││a"]),
        // A mark that isn't one yet stays as it's typed.
        ("#", ["#"]), ("-", ["-"]), ("1.", ["1."]), (">", [">"]), ("**a", ["**a"]), ("a * b", ["a * b"]),
        ("****", ["rule ****"]), ("** a**", ["** a**"]),
        // Code: its fences aren't shown, its lines are as they are.
        ("```swift\nlet x = 1\n\n  y\n```\n", ["code^ let x = 1", "code ", "code$   y"]), ("```\na\n```", ["code^$ a"]),
        ("    a\n    b\n", ["code^ a", "code$ b"]),
        ("- a\n\n  ```\n  x\n    y\n  ```", ["• a", "code^ x", "code$   y"]),
        ("> ```\n> x\n> ```", ["│code^$ x"]), ("```\n```", ["source ```\n```"]), ("```\na", ["code^$ a"]),
        ("---\nname: x\n---\n\nText", ["code^$ name: x", "Text"]),
        // What is drawn whole.
        ("| a | b |\n|---|---|\n| 1 | 2 |\n\nx", ["table | a | b |\n|---|---|\n| 1 | 2 |", "x"]),
        ("a\n\n![p](x.png)", ["a", "page ![p](x.png)"]), ("<div>\nx\n</div>", ["page <div>\nx\n</div>"]),
        ("```mermaid\ngraph\n```", ["page ```mermaid\ngraph\n```"]), ("> [!NOTE]\n> x", ["page > [!NOTE]\n> x"]),
        ("a\n\n---\n\nb", ["a", "rule ---", "b"]), ("cost $5\n\n$x^2$", ["cost $5", "page $x^2$"]),
        // A formula begins and ends on one line.
        ("a $x\nb$ c", ["a $x b$ c"]), ("a $x\r\nb$ c", ["a $x b$ c"]),
        ("[a][r]\n\n[r]: http://e.com\n", ["a", "source [r]: http://e.com"])
    ] as [(String, [String])])
func aTextIsAPage(md: String, rows: [String]) { #expect(page(md) == rows) }

/// What's drawn whole is drawn by itself: its lines without the marks of the quote or the item it's in.
@Test(
    arguments: [
        ("a\n\n| b |\n|---|\n| é |\n\nc", "| b |\n|---|\n| é |"),
        ("- a\n\n  | b |\n  |---|\n  | c |", "| b |\n|---|\n| c |"),
        ("- a\n\n  | b |\n  |---|\n  | c\u{2028}  d |", "| b |\n|---|\n| c\u{2028}  d |"),
        ("> | b |\n> |---|\n> | > |", "| b |\n|---|\n| > |"), ("> <div>\n>   x\n> </div>", "<div>\n  x\n</div>")
    ])
func whatIsDrawnStandsByItself(md: String, source: String) throws {
    let row = try #require(PageMap(md).rows.first { if case .object = $0.kind { true } else { false } })
    #expect(row.source(in: md as NSString) == source)
}

/// The styles in a text: each with its words, and nothing hidden that isn't a mark.
@Test(
    arguments: [
        ("a **b** _c_ ~~d~~ `e`", "a b c d e", [("b", .bold), ("c", .italic), ("d", .strike), ("e", .code)]),
        ("***x*** **a _b_ c**", "x a b c", [("**x**", .italic), ("x", .bold), ("a _b_ c", .bold), ("b", .italic)]),
        ("é😀 **ö😀** x", "é😀 ö😀 x", [("ö😀", .bold)]), ("`` a`b ``", "a`b", [("a`b", .code)]),
        ("[t **b**](u \"n\") x", "t b x", [("t **b**", .link("u")), ("b", .bold)]),
        (
            "<https://e.com> at https://a.b/c.", "https://e.com at https://a.b/c.",
            [("https://e.com", .link("https://e.com")), ("https://a.b/c", .link("https://a.b/c"))]
        ),
        (#"1\. a\*b \x"#, #"1. a*b \x"#, []), ("[](u) [x]", "[](u) [x]", []),
        // One `~` means "about" and strikes nothing out.
        ("5~10 **or 20~30** ~c~", "5~10 or 20~30 ~c~", [("or 20~30", .bold)]),
        ("~~5~10~~ [é~a](~/b~c)", "5~10 é~a", [("5~10", .strike), ("é~a", .link("~/b~c"))]),
        ("a\n**b**\n  `c`", "a b c", [("b", .bold), ("c", .code)]),
        ("[a\n  **b**](u) *c\n d*", "a b c d", [("a\n  **b**", .link("u")), ("b", .bold), ("c\n d", .italic)]),
        ("x [a\n**b**\n  c](u) _d_", "x a b c d", [("a\n**b**\n  c", .link("u")), ("b", .bold), ("d", .italic)])
    ] as [(String, String, [(String, PageMap.Style)])])
func stylesAreFound(md: String, shown: String, spans: [(String, PageMap.Style)]) {
    let map = PageMap(md), text = md as NSString
    #expect(page(md) == [shown])
    let found = map.spans.map { "\(text.substring(with: $0.inner)) \($0.style)" }
    #expect(found.sorted() == spans.map { "\($0.0) \($0.1)" }.sorted())
}

/// The same after a hard break, and inside a list or a quote.
@Test(
    arguments: [
        ("- **a\\\n  b** `c`", ["a\\\n  b", "c"]), ("> x\\\n> **a**\\\n>  _é_ `c`", ["a", "é", "c"]),
        ("1. é **a**\n   *b*\n   [c](u)", ["a", "b", "c"]), ("> - a\n>   **b\n>   c**", ["b\n>   c"]),
        ("a  \n **b**", ["b"]), ("- [ ] a **b**\n  *c*", ["b", "c"]), ("## a **b** ##", ["b"]),
        ("a\r\n  **b**\r\n _c_", ["b", "c"]),
        ("[a](u\n \"t\") **b**", ["a", "b"]), ("`a\n  b` **c**", ["a\n  b", "c"])
    ])
func stylesAreFoundOnAnyLine(md: String, words: [String]) {
    let map = PageMap(md)
    #expect(map.spans.map { (md as NSString).substring(with: $0.inner) } == words)
}

/// What the editor relies on, for any text: the rows cover it from end to end, each ends with its line, its words are
/// inside it, and what's hidden doesn't overlap. The texts are the repository's own, cut anywhere, as while typing.
@Test func anyTextIsCoveredByItsRows() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let files = [
        "README.md", "docs/architecture.md", "docs/extensions.md", "docs/glossary.md", "docs/phone.md",
        "Sources/Core/Resources/extensions.md"
    ]
    var random = SystemRandomNumberGenerator()
    for file in files {
        let whole = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
        for turn in 0..<12 {
            let text =
                turn == 0 ? whole : String(whole.prefix(Int.random(in: 0...min(whole.count, 9000), using: &random)))
            let map = PageMap(text), string = text as NSString
            var at = 0
            for row in map.rows {
                #expect(row.range.location == at, "\(file) \(row)")
                #expect(row.text.location >= at && NSMaxRange(row.text) <= NSMaxRange(row.range), "\(file) \(row)")
                at = NSMaxRange(row.range)
                #expect(at == string.length || string.character(at: at - 1) == 10, "\(file) \(row)")
            }
            #expect(at == string.length)
            #expect(zip(map.hidden, map.hidden.dropFirst()).allSatisfy { NSMaxRange($0) < $1.location })
            #expect(map.hidden.allSatisfy { $0.length > 0 && NSMaxRange($0) <= string.length })
        }
    }
}

/// A link to a heading finds it as the reading page names it; what's drawn apart gets the links' definitions, without
/// the footnotes.
@Test func aPageKnowsItsHeadingsAndDefinitions() {
    let text = "# Plan\n\n## Before *launch*\n\n## Plan\n\n[site]: https://a.b\n[^1]: A note\n", map = PageMap(text)
    #expect(map.heading(named: "before-launch", in: text) == (text as NSString).range(of: "Before").location)
    #expect(
        map.heading(named: "plan-1", in: text) == (text as NSString).range(of: "Plan", options: .backwards).location)
    #expect(map.heading(named: "gone", in: text) == nil)
    #expect(map.definitions(in: text) == "[site]: https://a.b")
}

/// The page of things drawn whole: a box for each, with the definitions any of them can use.
@Test func objectsAreDrawnOnAPageOfTheirOwn() {
    let made = MarkdownHTML.objects(
        [("| A | B |\n|---|---|\n| [x][site] | 2 |", 700), ("![p](p.png)", 320)], definitions: "[site]: https://a.b",
        baseURL: nil, look: (dark: false, page: nil, link: "#0a84ff"))
    #expect(made.html.components(separatedBy: "<section style=").count == 3)
    #expect(made.html.contains("width:320") && made.html.contains("--link:#0a84ff"))
    #expect(made.html.contains(#"<a href="https://a.b">x</a>"#))
    #expect(made.scripts.isEmpty)   // no diagram and no formula: neither script is needed
}

/// Only what shows something from the disk needs leave to read the text's folder.
@Test(arguments: [
    ("| [a](b.md) |\n|---|\n| src |", false), ("```mermaid\ngraph TD\nA --> B\n```", false), ("$$\nx = 1\n$$", false),
    ("<p align=\"center\"><b>a</b></p>", false), ("![a](https://a.b/c.png)", false), ("![a](c.png)", true),
    ("| ![a](c.png) |\n|---|", true), ("<p><img src='c.png'></p>", true), ("<p><IMG SRC = c.png></p>", true),
    ("<p><img src=\"https://a.b/c.svg\"></p>", false), ("<p><img src=\"https://a.b/c\"><img src=\"d\"></p>", true),
    ("<picture><source srcset=\"c.png\"></picture>", true),
    ("```mermaid\ngraph TD\nA@{ img: \"c.png\" }\n```", true),
    ("```mermaid\ngraph TD\nA[\"<img src='c.png'>\"]\n```", true)
])
func aPictureBesideTheTextIsReadFromTheDisk(source: String, reads: Bool) {
    let made = MarkdownHTML.objects(
        [(source, 700)], definitions: "", baseURL: URL(fileURLWithPath: "/tmp/"),
        look: (dark: false, page: nil, link: "#0a84ff"))
    #expect(made.readsFiles == reads)
}

/// Shown as it's written, nothing is drawn whole: what the page draws is read as words, with its marks.
@Test func aWrittenTextIsWordsAndMarks() {
    for (md, words) in [
        ("![a](b.png) and **c**\n", ["a and c"]), ("Line <br> **b**\n", ["Line  b"]), ("$x$ and *y*\n", ["$x$ and y"]),
        ("> [!NOTE]\n> **b**\n", ["[!NOTE] b"]), ("```mermaid\ngraph\n```\n", ["graph"]),
        ("<div>\n</div>\n", ["<div>\n</div>"]), ("```\n```\n", ["```\n```"])
    ] {
        let map = PageMap(written: md)
        #expect(map.rows.map { shown($0, map, md as NSString) } == words, "\(md)")
        #expect(!map.rows.contains { if case .object = $0.kind { true } else { false } }, "\(md)")
    }
    #expect(PageMap(written: "| A |\n|---|\n").rows.map(\.kind) == [.object(.table)])
}
