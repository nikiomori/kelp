import Foundation
import Testing

@testable import Markdown

/// A text with its caret as `‸`.
private func read(_ marked: String) -> (writer: PageWriter, caret: NSRange) {
    let at = (marked as NSString).range(of: "‸"), text = marked.replacingOccurrences(of: "‸", with: "")
    return (PageWriter(text, PageMap(text)), NSRange(location: at.length == 0 ? 0 : at.location, length: 0))
}

private func made(_ edit: PageWriter.Edit?, _ writer: PageWriter) -> String {
    guard let edit else { return "nothing" }
    let text = writer.text.replacingCharacters(in: edit.range, with: edit.text) as NSString
    return text.replacingCharacters(in: NSRange(location: edit.selection.location, length: 0), with: "‸")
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
    ])
func aBlockGoesPastItsNeighbour(up: String, down: String) {
    let (writer, caret) = read(up)
    #expect(made(writer.move(caret, down: true), writer) == down)
    let (back, there) = read(down)
    #expect(made(back.move(there, down: false), back) == up)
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
        ("- One‸", .heading(1), "# One‸"), ("‸", .heading(1), "# ‸"), ("‸", .code, "```\n‸\n```")
    ] as [(String, PageWriter.Shape, String)])
func aParagraphTurnsInto(before: String, shape: PageWriter.Shape, after: String) {
    let (writer, caret) = read(before)
    #expect(made(writer.turn(caret, into: shape), writer) == after)
}

@Test func severalParagraphsTurnTogether() {
    let text = "One\n\nTwo\n\n- Three\n\nFour", writer = PageWriter(text, PageMap(text))
    let all = NSRange(location: 1, length: (text as NSString).range(of: "Three").location + 2)
    let edit = writer.turn(all, into: .box)
    #expect(
        edit.map { (text as NSString).replacingCharacters(in: $0.range, with: $0.text) }
            == "- [ ] One\n- [ ] Two\n- [ ] Three\n\nFour")
    let numbers = writer.turn(all, into: .number)
    #expect(
        numbers.map { (text as NSString).replacingCharacters(in: $0.range, with: $0.text) }
            == "1. One\n2. Two\n3. Three\n\nFour")
    #expect(writer.turn(NSRange(location: 1, length: 0), into: .text) == nil)
    #expect(numbers.map { ($0.selection.location, $0.selection.length) } ?? (0, 0) == (4, 16))   // "ne" to "Thr"
    let loose = "- a\n\n- b", items = PageWriter(loose, PageMap(loose))
    let turned = items.turn(NSRange(location: 2, length: 6), into: .number)
    #expect(turned.map { (loose as NSString).replacingCharacters(in: $0.range, with: $0.text) } == "1. a\n\n2. b")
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
    ])
func aBlockIsCopiedAndDeleted(text: String, twice: String, gone: String, copied: String) {
    let (writer, caret) = read(text), block = writer.block(writer.map.row(at: caret.location))
    #expect(made(writer.duplicate(block), writer) == twice)
    #expect(made(writer.remove(block), writer) == gone)
    #expect(writer.markdown(of: block) == copied)
}

/// An item dropped among others goes as deep as the line that showed where; a heading takes its section with it.
@Test func aBlockLandsWhereItsDropped() {
    let (list, caret) = read("- a\n- b\n  - c\n- d‸\n\nEnd"), block = list.block(3)
    let places = list.landings(for: block)
    #expect(places.map(\.row) == [0, 1, 2, 3, 4, 5])
    #expect(places.map(\.depths) == [1...1, 1...1, 2...2, 1...2, 1...2, 1...1])
    #expect(made(list.move(block, before: 2, depth: 2, selection: caret), list) == "- a\n- b\n  - d‸\n  - c\n\nEnd")
    #expect(made(list.move(block, before: 4, depth: 2, selection: caret), list) == "- a\n- b\n  - c\n  - d‸\n\nEnd")
    #expect(made(list.move(block, before: 0, depth: 1, selection: caret), list) == "- d‸\n- a\n- b\n  - c\n\nEnd")
    #expect(made(list.move(block, before: 5, depth: 1, selection: caret), list) == "- a\n- b\n  - c\n\nEnd\n\n- d‸")
    let (page, at) = read("# T\n\nIntro\n\n## A‸\n\na\n\n## B\n\nb")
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
    ] as [(String, PageWriter.Addition, String)])
func aSlashPutsIn(before: String, what: PageWriter.Addition, after: String) {
    let (writer, caret) = read(before)
    let slash = writer.text.range(of: "/", options: .backwards).location
    let typed = NSRange(location: slash, length: caret.location - slash)
    #expect(made(writer.add(what, over: typed), writer) == after)
}

@Test(arguments: [
    ("‸", "![](p.png)\n\n‸"), ("a‸b", "ab\n\n![](p.png)\n\n‸"), ("a‸\n\nb", "a\n\n![](p.png)\n\n‸b"),
    ("a\n\n‸\n\nb", "a\n\n![](p.png)\n\n‸b"), ("- a‸\n- b", "- a\n\n![](p.png)\n\n- ‸b")
])
func aPictureIsAParagraph(before: String, after: String) {
    let (writer, caret) = read(before)
    #expect(made(writer.addPicture("p.png", name: "", at: caret.location), writer) == after)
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
