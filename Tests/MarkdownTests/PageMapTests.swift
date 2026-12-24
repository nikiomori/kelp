import Foundation
import Testing

@testable import Markdown

/// The page a text makes, a row to a line: what stands before its words, then the words that show.
func page(_ md: String) -> [String] {
    let map = PageMap(md), text = md as NSString
    return map.rows.map { row in
        var shown: [unichar] = []
        for at in row.text.location..<NSMaxRange(row.text) where !map.hidden.contains(where: { NSLocationInRange(at, $0) }) {
            shown.append(map.joins.contains(at) ? 32 : text.character(at: at))
        }
        let words = String(utf16CodeUnits: shown, count: shown.count)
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
        // A paragraph wrapped by hand is one, its line breaks spaces.
        ("one\ntwo\n  three\n", ["one two three"]), ("one\r\ntwo\r\n\r\nthree\r\n", ["one two", "three"]),
        ("one\\\ntwo  \nthree", ["one", "↳two", "↳three"]),
        // Every second blank line is an empty paragraph to type on.
        ("", [""]), ("\n", [""]), ("a\n\n", ["a", ""]), ("a\n\n\n", ["a", ""]), ("a\n\n\nb", ["a", "b"]),
        ("a\n\n\n\nb", ["a", "", "b"]), ("\n\nb", ["", "b"]), ("\nb", ["b"]), ("a\n\n\n\n\n\nb", ["a", "", "", "b"]),
        // Lists.
        ("- a\n- b\n  - c\n    d\n\n1. x\n2. y", ["• a", "• b", "  • c d", "1. x", "2. y"]),
        ("3) x\n\n4) y\n\n   more", ["3. x", "4. y", "more"]), ("- [x] a\n- [ ] b\n- [ ] \n", ["☑ a", "☐ b", "☐ "]),
        ("- \n- b", ["• ", "• b"]), ("a\n\n- ", ["a", "• "]), ("- # T\n", ["• # T"]),
        // Quotes.
        ("> a\n> b\n>\n> c", ["│a b", "│c"]), ("> - a\n> - b", ["│• a", "│• b"]), ("> a\n>\n> ", ["│a", "│"]),
        ("> a\nlazy", ["│a lazy"]), ("> ", ["│"]), (">> a", ["││a"]),
        // A mark that isn't one yet stays as it's typed.
        ("#", ["#"]), ("-", ["-"]), ("1.", ["1."]), (">", [">"]), ("**a", ["**a"]), ("a * b", ["a * b"]),
        ("****", ["rule ****"]), ("** a**", ["** a**"]),
        // Code: its fences aren't shown, its lines are as they are.
        ("```swift\nlet x = 1\n\n  y\n```\n", ["code^ let x = 1", "code ", "code$   y"]), ("```\na\n```", ["code^$ a"]),
        ("    a\n    b\n", ["code^ a", "code$ b"]), ("- a\n\n  ```\n  x\n    y\n  ```", ["• a", "code^ x", "code$   y"]),
        ("> ```\n> x\n> ```", ["│code^$ x"]), ("```\n```", ["source ```\n```"]), ("```\na", ["code^$ a"]),
        ("---\nname: x\n---\n\nText", ["code^$ name: x", "Text"]),
        // What is drawn whole.
        ("| a | b |\n|---|---|\n| 1 | 2 |\n\nx", ["table | a | b |\n|---|---|\n| 1 | 2 |", "x"]),
        ("a\n\n![p](x.png)", ["a", "page ![p](x.png)"]), ("<div>\nx\n</div>", ["page <div>\nx\n</div>"]),
        ("```mermaid\ngraph\n```", ["page ```mermaid\ngraph\n```"]), ("> [!NOTE]\n> x", ["page > [!NOTE]\n> x"]),
        ("a\n\n---\n\nb", ["a", "rule ---", "b"]), ("cost $5\n\n$x^2$", ["cost $5", "page $x^2$"]),
        ("[a][r]\n\n[r]: http://e.com\n", ["a", "source [r]: http://e.com"])
    ] as [(String, [String])])
func aTextIsAPage(md: String, rows: [String]) { #expect(page(md) == rows) }

/// The styles in a text: each with its words, and nothing hidden that isn't a mark.
@Test(
    arguments: [
        ("a **b** _c_ ~~d~~ `e`", "a b c d e", [("b", .bold), ("c", .italic), ("d", .strike), ("e", .code)]),
        ("***x*** **a _b_ c**", "x a b c", [("**x**", .italic), ("x", .bold), ("a _b_ c", .bold), ("b", .italic)]),
        ("é😀 **ö😀** x", "é😀 ö😀 x", [("ö😀", .bold)]), ("`` a`b ``", "a`b", [("a`b", .code)]),
        ("[t **b**](u \"n\") x", "t b x", [("t **b**", .link("u")), ("b", .bold)]),
        ("<https://e.com> at https://a.b/c.", "https://e.com at https://a.b/c.",
         [("https://e.com", .link("https://e.com")), ("https://a.b/c", .link("https://a.b/c"))]),
        (#"1\. a\*b \x"#, #"1. a*b \x"#, []), ("[](u) [x]", "[](u) [x]", []), ("a\n**b**\n  `c`", "a b c", [("b", .bold), ("c", .code)])
    ] as [(String, String, [(String, PageMap.Style)])])
func stylesAreFound(md: String, shown: String, spans: [(String, PageMap.Style)]) {
    let map = PageMap(md), text = md as NSString
    #expect(page(md) == [shown])
    let found = map.spans.map { "\(text.substring(with: $0.inner)) \($0.style)" }
    #expect(found.sorted() == spans.map { "\($0.0) \($0.1)" }.sorted())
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
            let text = turn == 0 ? whole : String(whole.prefix(Int.random(in: 0...min(whole.count, 9000), using: &random)))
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
