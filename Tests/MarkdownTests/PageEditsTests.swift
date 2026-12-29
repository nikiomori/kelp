import Foundation
import Testing

@testable import Markdown

/// A text after an edit, and the map made from the one before it.
private struct Edited {
    var text: NSString, map: PageMap
    /// Whether only the blocks around the edit were read.
    var isPart = false

    init(_ text: String, written: Bool) {
        self.text = text as NSString
        map = written ? PageMap(written: text) : PageMap(text)
    }

    mutating func replace(_ range: NSRange, with words: String, written: Bool) {
        text = text.replacingCharacters(in: range, with: words) as NSString
        let edited = NSRange(location: range.location, length: (words as NSString).length)
        let delta = edited.length - range.length
        isPart = map.patched(text, edited, delta, written: written) != nil
        map = map.read(text, edited: edited, delta, written: written)
    }

    func isRight(written: Bool) -> Bool {
        map == (written ? PageMap(written: text as String) : PageMap(text as String))
    }
}

/// A letter in the middle of a long page (‸) reads the blocks around it. What an edit can change far below or above is
/// read whole: front matter, a link's definition, code that isn't closed. The map is always that of the whole text.
@Test(
    arguments: [
        ("a‸ b", "x", true), ("# T‸", "x", true), ("- a\n- b‸\n- c", "x", true), ("- [ ] ‸a\n- b", "x", true),
        ("a\n‸b", "\n", true), ("a ‸**b** c", "*", true), ("```\na‸\n```", "\n\n", true), ("a‸\n\nb", "\n---", true),
        ("| a | b |\n|---|---|\n| 1‸ | 2 |", "x", true), ("> a\n> b‸", "x", true), ("1. a\n2. b‸\n3. c", "\n5. ", true),
        ("a‸", "\n===", true), ("<div>\n‸x\n</div>", "y", true), ("a‸", "\n    b", true), ("‸", "x", true),
        ("a\n\n‸b", "```\n", false), ("a\n\n‸b", "<!-- ", false), ("[c‸", "]: d", false),
        ("[c‸\nT\n===", "]: d", false), ("- [c‸", "]: d", false), ("> [c‸", "]: d", false),
        ("a\n\n‸[c]", "[c]: d\n\n", false), ("[c]‸\n\na\n\nb\n\nc\n\n> [!NOTE]\n> x\n>\n> [c]: d", "x", false),
        ("[c]‸\n\na\n\nb\n\nc\n\n^[e]: x\n[c]: d\nf", "x", false), ("a\n\n\u{FEFF}# T\n\nb‸", "x", true)
    ])
func anEditReadsTheBlocksAroundIt(marked: String, typed: String, isPart: Bool) {
    let block = "Some *words* of a [page][c].\n\n- an item\n- [ ] another\n\n"
    let long = String(repeating: block, count: 40) + marked + "\n\n" + String(repeating: block, count: 40)
    let at = (long as NSString).range(of: "‸").location, text = long.replacing("‸", with: "")
    for written in [false, true] {
        var page = Edited(text, written: written)
        page.replace(NSRange(location: at, length: 0), with: typed, written: written)
        #expect(page.isRight(written: written), "typed, written: \(written)")
        #expect(page.isPart == isPart, "written: \(written)")
        page.replace(NSRange(location: at, length: (typed as NSString).length), with: "", written: written)
        #expect(page.isRight(written: written), "taken back, written: \(written)")
    }
}

/// The block a file starts with ends at the first `---` under it, wherever that is typed.
@Test(arguments: ["---\nname: x\n\na\n\nb‸\n\nc", "---\nname: x‸\n---\n\na", "--‸\nname: x\n---\n\na\n\nb"])
func aFilesFirstBlockIsReadWhole(marked: String) {
    let at = (marked as NSString).range(of: "‸").location
    var page = Edited(marked.replacing("‸", with: ""), written: false)
    for typed in ["-", "\n", "---", "\n"] {
        page.replace(NSRange(location: at, length: 0), with: typed, written: false)
        #expect(page.isRight(written: false), "\(typed)")
    }
}

/// Any edits, one after another, in the repository's own texts: marks that change what's around them, and pieces of the
/// text put elsewhere.
@Test(arguments: [("docs/extensions.md", 1), ("docs/phone.md", 2), ("README.md", 3)] as [(String, UInt64)])
func anyEditGivesTheMapOfTheWholeText(file: String, seed: UInt64) throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    let whole = String(try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8).prefix(6000))
    let marks = [
        "`", "```\n", "~~~\n", "*", "**", "\n", "\n\n", "\\\n", "  \n", "> ", "- ", "\n- ", "\n- [ ] ", "1. ", "\n2) ",
        "# ",
        "é", "👩‍👩‍👧", "[a](b)", "<!-- x -->", "<!--", "|", "\n|---|---|\n", "a | b", "    ", "\r\n", "\r", "$x$", "$$\n",
        "![p](q)", "[c]: d\n", "]:", "---\n", "\n===\n", "<div>\n", "> [!NOTE]\n", "> [c]: d\n", "a", " "
    ]
    var random = Seeded(state: seed)
    for written in [false, true] {
        var page = Edited(whole, written: written)
        for _ in 0..<150 {
            let length = page.text.length, at = Int.random(in: 0...length, using: &random)
            let gone = Bool.random(using: &random) ? 0 : min(length - at, Int.random(in: 1...40, using: &random))
            let from = Int.random(in: 0...length, using: &random)
            let piece = NSRange(location: from, length: min(length - from, Int.random(in: 0...200, using: &random)))
            func full(_ range: NSRange) -> NSRange {
                range.length == 0 && range.location == length
                    ? range : page.text.rangeOfComposedCharacterSequences(for: range)
            }
            let isMark = Int.random(in: 0..<4, using: &random) > 0
            let words = isMark ? marks.randomElement(using: &random) ?? "" : page.text.substring(with: full(piece))
            let range = gone > 0 ? full(NSRange(location: at, length: gone)) : NSRange(location: at, length: 0)
            let before = page.text
            page.replace(range, with: words, written: written)
            try #require(page.isRight(written: written), "\(range) of \(before) became \(words)")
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
