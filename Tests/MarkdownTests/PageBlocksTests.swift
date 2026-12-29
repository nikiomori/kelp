import Foundation
import Testing

@testable import Markdown

/// A text with its caret as `‸`, in a file whose lines end with `lineBreak`.
private func read(_ marked: String, _ lineBreak: String = "\n") -> (writer: PageWriter, caret: NSRange) {
    let marked = marked.ended(lineBreak)
    let at = (marked as NSString).range(of: "‸"), text = marked.replacingOccurrences(of: "‸", with: "")
    return (PageWriter(text, PageMap(text)), NSRange(location: at.length == 0 ? 0 : at.location, length: 0))
}

private func made(_ edit: PageWriter.Edit?, _ writer: PageWriter, _ lineBreak: String = "\n") -> String {
    guard let edit = edit?.ended(lineBreak) else { return "nothing" }
    let text = writer.text.replacingCharacters(in: edit.range, with: edit.text) as NSString
    return text.replacingCharacters(in: NSRange(location: edit.selection.location, length: 0), with: "‸")
        .plain(lineBreak)
}

/// ⌥↓ (and ⌥↑, which takes it back).
@Test(
    arguments: [
        ("one‸\n\ntwo\n\nthree", "two\n\none‸\n\nthree"), ("one‸\n\ntwo\n", "two\n\none‸\n"),
        ("- a‸\n- b\n- c", "- b\n- a‸\n- c"), ("- a‸\n  - in\n- b", "- b\n- a‸\n  - in"),
        ("- a\n  - b‸\n  - c\n- d", "- a\n  - c\n  - b‸\n- d"), ("- a‸\n\n- b", "- b\n\n- a‸"),
        ("1. a‸\n2. b\n3. c", "1. b\n2. a‸\n3. c"), ("1. a‸\n1. b", "1. b\n1. a‸"),
        ("3. a\n4. b‸\n5. c", "3. a\n4. c\n5. b‸"),
        ("- [ ] a‸\n- [x] b\n\nEnd", "- [x] b\n- [ ] a‸\n\nEnd"),
        ("> a‸\n>\n> b\n\nc", "c\n\n> a‸\n>\n> b"), ("```\na‸\n```\n\nb", "b\n\n```\na‸\n```"),
        ("Words‸\n\n# T\n\nMore", "# T\n\nWords‸\n\nMore"),
        ("# T\n\n## A‸\n\na\n\n## B\n\nb", "# T\n\n## B\n\nb\n\n## A‸\n\na"),
        ("Words‸\n\n- a\n- b", "- a\n\nWords‸\n\n- b"),
        ("Words‸\n\n| A |\n|---|\n| 1 |\n", "| A |\n|---|\n| 1 |\n\nWords‸\n")
    ], ["\n", "\r\n"])
func aBlockGoesPastItsNeighbour(row: (up: String, down: String), lineBreak: String) {
    let (writer, caret) = read(row.up, lineBreak)
    #expect(made(writer.move(caret, down: true), writer, lineBreak) == row.down)
    let (back, there) = read(row.down, lineBreak)
    #expect(made(back.move(there, down: false), back, lineBreak) == row.up)
}

@Test(arguments: [
    ("one‸", true), ("one\n\ntwo‸", true), ("‸one\n\ntwo", false), ("- a\n  - b‸\n- c", true), ("- a\n  - b‸", false),
    ("‸", true)
])
func aBlockWithNoNeighbourStays(text: String, down: Bool) {
    let (writer, caret) = read(text)
    #expect(writer.move(caret, down: down) == nil)
}

/// Turn Into, and "Text ▾" over a selection.
@Test(
    arguments: [
        ("On‸e", .heading(2), "## On‸e"), ("one\ntw‸o", .heading(1), "# one tw‸o"), ("# On‸e", .text, "On‸e"),
        ("# On‸e", .heading(3), "### On‸e"), ("On‸e", .bullet, "- On‸e"), ("- On‸e", .text, "On‸e"),
        ("- On‸e", .number, "1. On‸e"), ("1. a\n2. b‸", .box, "1. a\n- [ ] b‸"), ("- [x] On‸e", .bullet, "- On‸e"),
        ("1. a\n2. b‸\n3. c", .text, "1. a\n\nb‸\n\n1. c"), ("> a\n> b‸c", .bullet, "- a\n  b‸c"),
        ("- a‸\n  - in", .number, "1. a‸\n   - in"), ("One‸", .quote, "> One‸"), ("> One‸", .text, "One‸"),
        ("> One‸", .bullet, "- One‸"), ("let a‸", .code, "```\nlet a‸\n```"), ("```\nlet a‸\n```", .text, "let a‸"),
        ("a\n\nb‸\n\nc", .bullet, "a\n\n- b‸\n\nc"), ("# T\nb‸\n\nc", .quote, "# T\n\n> b‸\n\nc"),
        ("- One‸", .heading(1), "# One‸"), ("‸", .heading(1), "# ‸"), ("‸", .code, "```\n‸\n```"),
        ("a\n```\nb‸\n```\nc", .text, "a\n\nb‸\n\nc"), ("```\n    a‸\n```", .text, "a‸"),
        ("```\na\n\nb‸\n```\n\nc", .box, "- [ ] a\\\n  b‸\n\nc"), ("```\na\nb‸\nc\n```", .text, "a\\\nb‸\\\nc"),
        ("- a\\\n  b‸", .number, "1. a\\\n   b‸"), ("- a\\\n  b‸\n- c", .heading(2), "## a b‸\n\n- c"),
        ("a\\\nb‸\n\n- c", .bullet, "- a\\\n  b‸\n\n- c"), ("```\na\nb‸\n```\n\n- c", .bullet, "- a\\\n  b‸\n\n- c"),
        // What is in an item stays there, line by line; code leaves a quote, as words do.
        ("- a\n\n  b‸\n  c\n- d", .quote, "- a\n\n  > b‸\n  > c\n\n- d"),
        ("- a\n\n  b‸\n  c\n- d", .code, "- a\n\n  ```\n  b‸\n  c\n  ```\n\n- d"),
        ("- a\n\n  ```\n  b‸\n  c\n  ```\n\n  d", .text, "- a\n\n  b‸\\\n  c\n\n  d"),
        ("- a\n  ```\n  b‸\n  ```\n  c", .box, "- a\n\n  - [ ] b‸\n\n  c"), ("> - a‸", .code, "> ```\n> a‸\n> ```"),
        ("> a\n>\n> ```\n> b‸\n> ```", .text, "> a\n\nb‸"),
        ("1. a‸\nb", .bullet, "- a‸\nb"),
        // What other programs break a line with doesn't end one here.
        ("a\u{2028}b\nc‸", .bullet, "- a\u{2028}b\n  c‸"), ("a\u{2028}b\nc‸", .heading(1), "# a\u{2028}b c‸")
    ] as [(String, PageWriter.Shape, String)], ["\n", "\r\n"])
func aParagraphTurnsInto(row: (before: String, shape: PageWriter.Shape, after: String), lineBreak: String) {
    let (writer, caret) = read(row.before, lineBreak)
    #expect(made(writer.turn(caret, into: row.shape), writer, lineBreak) == row.after)
}

/// What's selected (between the two `‸`) turns as one, and stays selected. Code becomes a paragraph of its own, also
/// right under another.
@Test(
    arguments: [
        ("O‸ne\n\nTwo\n\n- Thr‸ee\n\nFour", .box, "- [ ] O‸ne\n- [ ] Two\n- [ ] Thr‸ee\n\nFour"),
        ("O‸ne\n\nTwo\n\n- Thr‸ee\n\nFour", .number, "1. O‸ne\n2. Two\n3. Thr‸ee\n\nFour"),
        ("- ‸a\n\n- b‸", .number, "1. ‸a\n\n2. b‸"), ("O‸‸ne\n\nTwo", .text, nil), ("- a\\\n  b‸‸", .bullet, nil),
        ("‸One:\n```\nlet a\nlet b‸\n```", .bullet, "- ‸One:\n- let a\\\n  let b‸"),
        ("‸One:\n```\n\nlet a‸\n```", .bullet, "- ‸One:\n- let a‸"), ("‸One\n\n```\n\n‸\n```", .bullet, "- ‸One\n- ‸"),
        ("```\na\n\nb‸\n```\n\nc‸", .box, "- [ ] a\\\n  b‸\n- [ ] c‸"),
        ("‸One\n\n- Two‸", .bullet, "- ‸One\n- Two‸")
    ] as [(String, PageWriter.Shape, String?)], ["\n", "\r\n"])
func severalParagraphsTurnTogether(row: (before: String, shape: PageWriter.Shape, after: String?), lineBreak: String) {
    let parts = row.before.ended(lineBreak).components(separatedBy: "‸"), text = parts.joined()
    let selection = NSRange(location: parts[0].utf16.count, length: parts[1].utf16.count)
    let edit = PageWriter(text, PageMap(text)).turn(selection, into: row.shape)?.ended(lineBreak)
    let after = edit.map { edit in
        let after = NSMutableString(string: text)
        after.replaceCharacters(in: edit.range, with: edit.text)
        after.insert("‸", at: NSMaxRange(edit.selection))
        after.insert("‸", at: edit.selection.location)
        return (after as String).plain(lineBreak)
    }
    #expect(after == row.after)
}

/// The page was read again two or three times for each paragraph turned, and these took 8 seconds.
@Test(arguments: [(.number, "300. "), (.bullet, "- ")] as [(PageWriter.Shape, String)])
func manyParagraphsTurnInNoTime(shape: PageWriter.Shape, last: String) {
    let text = (1...300).map { "Paragraph \($0) of a long page.\n" }.joined(separator: "\n")
    let writer = PageWriter(text, PageMap(text)), all = NSRange(location: 0, length: text.utf16.count)
    var edit: PageWriter.Edit?
    let took = ContinuousClock().measure { edit = writer.turn(all, into: shape) }
    let made = edit.map { (text as NSString).replacingCharacters(in: $0.range, with: $0.text) }
    #expect(made?.hasSuffix("9 of a long page.\n\(last)Paragraph 300 of a long page.\n") == true)
    #expect(took < .seconds(2))
}

/// Duplicate, Delete and Copy as Markdown, on the block the caret is in.
@Test(
    arguments: [
        ("a‸\n\nb", "a\n\n‸a\n\nb", "‸b", "a"), ("- a\n- b‸\n- c\n", "- a\n- b\n- ‸b\n- c\n", "- a\n- ‸c\n", "- b"),
        ("1. a‸\n2. b", "1. a\n2. ‸a\n3. b", "1. ‸b", "1. a"),
        ("- a\n  - b‸\n    more", "- a\n  - b\n    more\n  - ‸b\n    more", "- a‸", "- b\n  more"),
        ("a\n\n> b‸\n> c\n", "a\n\n> b\n> c\n\n> ‸b\n> c\n", "a‸\n", "> b\n> c"),
        ("# T‸\n\na", "# T\n\n# ‸T\n\na", "‸a", "# T"),
        ("a‸", "a\n\n‸a", "‸", "a"),
        ("a\n\n```\nb‸\nc\n```\n\nd", "a\n\n```\nb\nc\n```\n\n```\n‸b\nc\n```\n\nd", "a\n\n‸d", "```\nb\nc\n```"),
        // The comment a line ends with (a task's id) is that line's alone.
        (
            "- [ ] a‸ <!-- k:1 -->\n- b", "- [ ] a <!-- k:1 -->\n- [ ] ‸a\n- b", "- ‸b",
            "- [ ] a"
        )
    ], ["\n", "\r\n"])
func aBlockIsCopiedAndDeleted(row: (text: String, twice: String, gone: String, copied: String), lineBreak: String) {
    let (writer, caret) = read(row.text, lineBreak), block = writer.block(writer.map.row(at: caret.location))
    #expect(made(writer.duplicate(block), writer, lineBreak) == row.twice)
    #expect(made(writer.remove(block), writer, lineBreak) == row.gone)
    #expect(writer.markdown(of: block).plain(lineBreak) == row.copied)
}

/// An item dropped among others goes as deep as the line that showed where; a heading takes its section with it.
@Test(arguments: ["\n", "\r\n"]) func aBlockLandsWhereItsDropped(lineBreak: String) {
    func made(_ edit: PageWriter.Edit?, _ writer: PageWriter) -> String { MarkdownTests.made(edit, writer, lineBreak) }
    let (list, caret) = read("- a\n- b\n  - c\n- d‸\n\nEnd", lineBreak), block = list.block(3)
    let places = list.landings(for: block)
    #expect(places.map(\.row) == [0, 1, 2, 3, 4, 5])
    #expect(places.map(\.depths) == [1...1, 1...1, 2...2, 1...2, 1...2, 1...1])
    #expect(made(list.move(block, before: 2, depth: 2, selection: caret), list) == "- a\n- b\n  - d‸\n  - c\n\nEnd")
    #expect(made(list.move(block, before: 4, depth: 2, selection: caret), list) == "- a\n- b\n  - c\n  - d‸\n\nEnd")
    #expect(made(list.move(block, before: 0, depth: 1, selection: caret), list) == "- d‸\n- a\n- b\n  - c\n\nEnd")
    #expect(made(list.move(block, before: 5, depth: 1, selection: caret), list) == "- a\n- b\n  - c\n\nEnd\n\n- d‸")
    let (page, at) = read("# T\n\nIntro\n\n## A‸\n\na\n\n## B\n\nb", lineBreak)
    #expect(page.landings(for: 2...3).map(\.row) == [0, 1, 2, 4, 5, 6])
    #expect(
        made(page.move(page.block(2, moves: true), before: 6, selection: at), page)
            == "# T\n\nIntro\n\n## B\n\nb\n\n## A‸\n\na")
}

/// What "/" puts on an empty line, with the letters typed after it gone.
@Test(
    arguments: [
        ("/h‸", .shape(.heading(1)), "# ‸"), ("a\n\n/‸\n\nb", .shape(.bullet), "a\n\n- ‸\n\nb"),
        ("a\n\n/te‸", .shape(.text), "a\n\n‸"), ("- a\n- /‸", .shape(.box), "- a\n- [ ] ‸"),
        ("/‸", .shape(.code), "```\n‸\n```"), ("- a\n- /‸", .shape(.heading(2)), "- a\n\n## ‸"),
        ("/‸", .rule, "---\n\n‸"), ("a\n\n/div‸\n\nb", .rule, "a\n\n---\n\n‸b"),
        ("- a\n- /‸", .rule, "- a\n\n---\n\n‸"),
        ("/‸", .table, "| ‸    |     |     |\n| --- | --- | --- |\n|     |     |     |\n|     |     |     |\n\n")
    ] as [(String, PageWriter.Addition, String)], ["\n", "\r\n"])
func aSlashPutsIn(row: (before: String, what: PageWriter.Addition, after: String), lineBreak: String) {
    let (writer, caret) = read(row.before, lineBreak)
    let slash = writer.text.range(of: "/", options: .backwards).location
    let typed = NSRange(location: slash, length: caret.location - slash)
    #expect(made(writer.add(row.what, over: typed), writer, lineBreak) == row.after)
}

@Test(
    arguments: [
        ("‸", "![](p.png)\n\n‸"), ("a‸b", "ab\n\n![](p.png)\n\n‸"), ("a‸\n\nb", "a\n\n![](p.png)\n\n‸b"),
        ("a\n\n‸\n\nb", "a\n\n![](p.png)\n\n‸b"), ("- a‸\n- b", "- a\n\n![](p.png)\n\n- ‸b")
    ], ["\n", "\r\n"])
func aPictureIsAParagraph(row: (before: String, after: String), lineBreak: String) {
    let (writer, caret) = read(row.before, lineBreak)
    #expect(made(writer.addPicture("p.png", name: "", at: caret.location), writer, lineBreak) == row.after)
}

@Test func selectedBlocksMoveTogether() {
    let text = "One\n\nTwo\n\n- a\n  - in\n- b\n\nEnd", writer = PageWriter(text, PageMap(text)),
        string = text as NSString
    func moved(_ from: String, _ to: String, down: Bool) -> String? {
        let start = string.range(of: from).location, end = NSMaxRange(string.range(of: to))
        return writer.move(NSRange(location: start, length: end - start), down: down).map {
            string.replacingCharacters(in: $0.range, with: $0.text)
        }
    }
    #expect(moved("ne", "Tw", down: true) == "- a\n  - in\n\nOne\n\nTwo\n\n- b\n\nEnd")
    #expect(moved("in", "b", down: false) == "One\n\n- a\n  - in\n- b\n\nTwo\n\nEnd")
    #expect(moved("One", "End", down: true) == nil)
}
