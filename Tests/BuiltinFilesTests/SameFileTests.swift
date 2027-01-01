import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinFiles

private let base = "a\nb\nc\nd\ne\n"

/// `mine` once `disk` is taken in.
private func together(_ base: String, _ mine: String, _ disk: String, agent: String? = "Claude") -> String {
    SameFile.merge(base: base, mine: mine, disk: disk, agent: agent).reversed().reduce(mine) {
        ($0 as NSString).replacingCharacters(in: $1.range, with: $1.text)
    }
}
private func piece(_ mine: String, _ disk: String, by: String = ", saved by Claude", end: String = "\n") -> String {
    "<<<<<<< Yours, not saved\n\(mine)=======\n\(disk)>>>>>>> On disk\(by)\(end)"
}

private let versions: [(String, String, String, String)] = [
    ("different lines", "a\nB\nc\nd\ne\n", "a\nb\nc\nD\ne\n", "a\nB\nc\nD\ne\n"),
    ("neighbouring lines", "a\nB\nc\nd\ne\n", "a\nb\nC\nd\ne\n", "a\nB\nC\nd\ne\n"),
    ("lines put in and taken out", "0\na\nb\nc\nd\ne\n", "a\nc\nd\ne\nf\n", "0\na\nc\nd\ne\nf\n"),
    ("the same change", "a\nB\nc\nd\ne\n", "a\nB\nc\nD\ne\n", "a\nB\nc\nD\ne\n"),
    ("the same line", "a\nB\nc\nd\ne\n", "a\nBB\nc\nD\ne\n", "a\n\(piece("B\n", "BB\n"))c\nD\ne\n"),
    ("a line I changed was taken out", "a\nB\nc\nd\ne\n", "a\nc\nd\ne\n", "a\n\(piece("B\n", ""))c\nd\ne\n"),
    ("a line I took out was changed", "a\nc\nd\ne\n", "a\nB\nc\nd\ne\n", "a\n\(piece("", "B\n"))c\nd\ne\n"),
    (
        "both put in at one place", "a\n1\nb\nc\nd\ne\n", "a\n2\nb\nc\nd\ne\n",
        "a\n\(piece("1\n", "2\n"))b\nc\nd\ne\n"
    ),
    (
        "a line put in beside a changed one", "a\nB\nc\nd\ne\n", "a\nb\n1\nc\nd\ne\n",
        "a\n\(piece("B\n", "b\n1\n"))c\nd\ne\n"
    ),
    ("two pieces", "A\nb\nc\nd\nE\n", "1\nb\nc\nd\n5\n", "\(piece("A\n", "1\n"))b\nc\nd\n\(piece("E\n", "5\n"))"),
    ("the end with no line break", "a\nb\nc\nd\nE", "a\nb\nc\nd\n5", "a\nb\nc\nd\n\(piece("E\n", "5\n", end: ""))")
]

/// Lines only one side changed come in as they are; lines both changed become a piece with both versions.
@Test(arguments: versions)
func twoVersionsArePutTogether(_ name: String, _ mine: String, _ disk: String, _ result: String) {
    #expect(together(base, mine, disk) == result, "\(name)")
}

@Test func aPieceKeepsTheFilesLineBreaksAndNamesNobodyWhenNobodyIsKnown() {
    #expect(
        together("a\r\nb\r\n", "A\r\nb\r\n", "1\r\nb\r\n", agent: nil)
            == "<<<<<<< Yours, not saved\r\nA\r\n=======\r\n1\r\n>>>>>>> On disk\r\nb\r\n")
    // "é" in two spellings is the same to Swift's ==, but not in the file.
    #expect(together("e\u{301}\nb\n", "e\u{301}\nB\n", "\u{e9}\nb\n").utf8.elementsEqual("\u{e9}\nB\n".utf8))
}

@Test func aPieceAtTheEndLeavesNoLineBreakThatNeitherSideHad() {
    let text = together(base, "a\nb\nc\nd\nE", "a\nb\nc\nd\n5")
    let left = MergeConflict.all(in: text)[0]
    #expect(left.resolving(text, keeping: .current) == "a\nb\nc\nd\nE")
    #expect(left.resolving(text, keeping: .both) == "a\nb\nc\nd\nE\n5")
}

/// The lines before an open piece, taken out here and changed on disk: a piece of their own before it, not inside it.
@Test func aChangeBeforeAnOpenPieceStaysOutOfIt() {
    let open = piece("B\n", "2\n")
    #expect(together("a\n2\nc\n", "\(open)c\n", "0\n2\nc\n") == "\(piece("", "0\n"))\(open)c\n")
}

private let laterVersions: [(String, String, String)] = [
    ("elsewhere", "a\n2\nc\nd\nE\n", "a\n\(piece("B\n", "2\n"))c\nd\nE\n"),
    ("in the piece", "a\n3\nc\nd\ne\n", "a\n\(piece("B\n", "3\n"))c\nd\ne\n"),
    ("in the piece and the line after it", "a\n3\nC\nd\ne\n", "a\n\(piece("B\n", "3\nC\n"))d\ne\n"),
    ("around the piece", "A\n2\nC\nd\ne\n", "A\n\(piece("B\n", "2\n"))C\nd\ne\n"),
    ("the piece's lines went", "a\nc\nd\ne\n", "a\n\(piece("B\n", ""))c\nd\ne\n"),
    ("it now says what mine says", "a\nB\nc\nd\ne\n", "a\nB\nc\nd\ne\n")
]

/// The agent saves again while a piece is open: the piece stays, with what the file has there now, and lines elsewhere
/// come in beside it. `disk` was taken in last.
@Test(arguments: laterVersions)
func anOpenPieceFollowsTheDisk(_ name: String, _ disk: String, _ result: String) {
    let last = "a\n2\nc\nd\ne\n", open = "a\n\(piece("B\n", "2\n"))c\nd\ne\n"
    let now = together(last, open, disk)
    if name == "in the piece and the line after it" {
        // The line after it is only the disk's, so it may stand in the piece or after it, but the piece stays whole.
        let left = MergeConflict.all(in: now)
        #expect(left.count == 1 && left.first?.resolving(now, keeping: .incoming) == disk)
    } else {
        #expect(now == result, "\(name)")
    }
}

/// Whatever the two sides did, keeping one side of every piece loses nothing of that side where they met, and using the
/// disk's side with no other edits gives the disk's version.
@Test func settlingEveryPieceGivesThatSide() {
    var random = Seeded(state: 7)
    for _ in 0..<2000 {
        func changed(_ lines: [String]) -> [String] {
            lines.flatMap { line -> [String] in
                switch Int.random(in: 0..<8, using: &random) {
                case 0: []
                case 1: [line, String(Int.random(in: 0..<3, using: &random))]
                case 2: [String(Int.random(in: 0..<3, using: &random))]
                default: [line]
                }
            }
        }
        func text(_ lines: [String]) -> String { lines.map { $0 + "\n" }.joined() }
        let lines = ["a", "b", "c", "a", "d", "e"], mine = changed(lines), disk = changed(lines)
        func settled(_ start: String, _ keep: MergeConflict.Keep) -> String {
            var out = start
            while let next = MergeConflict.all(in: out).first { out = next.resolving(out, keeping: keep) }
            return out
        }
        let once = together(text(lines), text(mine), text(disk))
        // Nothing changed on one side: the other's version whole.
        #expect(together(text(lines), text(lines), text(disk)) == text(disk))
        #expect(together(text(lines), text(mine), text(lines)) == text(mine))
        // The same version again changes nothing, open pieces or not.
        #expect(together(text(disk), once, text(disk)) == once, "\(mine) \(disk)")
        // Another version, changed anywhere: every piece stays whole, and the disk's sides are what the disk has now.
        let next = changed(disk), twice = together(text(disk), once, text(next))
        let markers = twice.split(separator: "\n").count { ["<<<<<<<", "=======", ">>>>>>>"].contains($0.prefix(7)) }
        #expect(markers == 3 * MergeConflict.all(in: twice).count, "\(mine) \(disk) \(next)")
        if settled(once, .incoming) == text(disk) {
            #expect(settled(twice, .incoming) == text(next), "\(mine) \(disk) \(next)")
        }
        // Either order meets at the same places.
        let turned = together(text(lines), text(disk), text(mine))
        #expect(settled(once, .current) == settled(turned, .incoming), "\(mine) \(disk)")
    }
}
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

/// Two versions with little in common are one hunk: the exact diff of them would take gigabytes.
@Test func filesWithLittleInCommonDontHang() {
    let hunks = SameFile.hunks(from: Array(0..<50_000), to: [0] + Array(100_000..<150_000))
    #expect(hunks == [SameFile.Hunk(base: 1..<50_000, new: 1..<50_001)])
}

private let leftovers: [(String, Int)] = [
    ("a\n\(piece("B\n", "2\n"))\(piece("C\n", "3\n"))", 2),
    ("a\n<<<<<<< Yours, not saved\nB\n", 1),
    ("B\n>>>>>>> On disk, saved by Claude\n", 1),
    ("let mark = \"<<<<<<< Yours, not saved\"\n", 0),
    ("<<<<<<< HEAD\na\n=======\nb\n>>>>>>> feature\n", 0)
]

/// Marker lines count as open even when a piece was half deleted by hand; text about them doesn't.
@Test(arguments: leftovers)
func piecesLeftAreCounted(_ text: String, _ left: Int) {
    #expect(MergeConflict.unsettled(in: text) == left)
}
