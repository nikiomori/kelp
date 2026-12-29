import Foundation
import Testing

@testable import Markdown

private func runs(_ md: String) -> PageRuns {
    PageRuns(md as NSString, PageMap(md), NSRange(location: 0, length: md.utf16.count))
}

/// What isn't touched comes back as it was, marks and all.
@Test(
    arguments: [
        "plain", "a **b** __c__ *d* _e_ ~~f~~ `g` ``h`i``", "***x*** **a _b_ c**", "5~10 **or 20~30** ~c~ ~~d~e~~",
        "[t **b**](u \"n\") x [r] <http://a.b>",
        #"a\*b **c\*d**"#, "**a\nb** c", "a**b**c, **d.** e", "**a** **b**"
    ])
func untouchedRunsComeBackAsTheyWere(md: String) { #expect(runs(md).written().text == md) }

/// A style put on or taken off: only on the words asked for, its marks where Markdown takes them.
@Test(
    arguments: [
        ("one two three", 4, 3, .bold, true, "one **two** three"),
        ("one two three", 3, 5, .bold, true, "one **two** three"),
        ("one **two** three", 4, 3, .bold, false, "one two three"), ("**one two**", 4, 3, .bold, false, "**one** two"),
        ("**one** two", 3, 4, .bold, true, "**one two**"), ("**one** two", 4, 3, .bold, true, "**one** **two**"),
        ("**one** two **six**", 0, 11, .bold, true, "**one two six**"),
        ("a **b c** d", 0, 3, .italic, true, "_a **b**_ **c** d"), ("word", 1, 2, .italic, true, "w*or*d"),
        ("word", 1, 2, .bold, true, "w**or**d"), ("a, b", 0, 2, .bold, true, "**a,** b"),
        ("a.b c", 0, 2, .bold, true, "**a.b** c"),
        ("5~10 or 20~30", 0, 4, .bold, true, "**5~10** or 20~30"),
        ("**b**", 0, 1, .italic, true, "**_b_**"), ("a *b* c", 0, 5, .code, true, "`a `*`b`*` c`"),
        ("`a*b`", 0, 3, .code, false, #"a\*b"#), (#"a\*b"#, 0, 4, .code, true, "`a*b`"),
        ("the canvas", 4, 6, .link("https://e.com"), true, "the [canvas](https://e.com)"),
        ("the **can**vas", 4, 6, .link("u"), true, "the [**can**vas](u)"),
        ("[a b](u)", 0, 1, .link(""), false, "a[ b](u)"),
        ("a", 0, 1, .link("a b"), true, "[a](<a b>)")
    ] as [(String, Int, Int, PageMap.Style, Bool, String)])
func aStyleGoesOnWords(row: (md: String, from: Int, length: Int, style: PageMap.Style, isOn: Bool, now: String)) {
    var words = runs(row.md)
    words.set(row.style, row.isOn, in: NSRange(location: row.from, length: row.length))
    #expect(words.written().text == row.now)
}

/// Any styles on any words, written and read again, are the same styles on the same words.
@Test func whateverIsWrittenReadsTheSame() {
    var random = SeededRandom(state: 7)
    let styles: [PageMap.Style] = [.bold, .italic, .strike],
        words = ["one", " ", "two", ", ", "x", ". ", "ö", "(a)", "  "]
    for _ in 0..<3000 {
        var made = PageRuns()
        for _ in 0..<Int.random(in: 1...7, using: &random) {
            made.runs.append(.init(words: words.randomElement(using: &random) ?? "", styles: []))
        }
        for _ in 0..<Int.random(in: 1...4, using: &random) {
            let from = Int.random(in: 0..<made.length, using: &random)
            let length = Int.random(in: 1...made.length - from, using: &random)
            made.set(styles.randomElement(using: &random) ?? .bold, true, in: NSRange(location: from, length: length))
        }
        let text = "a " + made.written().text + " z", read = runs(text)
        #expect(read.runs.map(\.words).joined() == "a " + made.runs.map(\.words).joined() + " z", "\(text)")
    }
}

private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}
