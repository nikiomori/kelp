import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private let patch = """
    diff --git a/Sources/Queue.swift b/Sources/Queue.swift
    index 1a..2b 100644
    --- a/Sources/Queue.swift
    +++ b/Sources/Queue.swift
    @@ -1,2 +1,3 @@
     func finish() {
    -    remove(file)
    --- and wait
    +    insert(file, at: 0)
    @@ -9 +10 @@
    +// The end
    --- /dev/null
    +++ b/New.sql
    @@ -0,0 +1 @@
    +SELECT 1;
    """

/// Of a patch in an answer the files' names and the lines are left, each with its side.
@Test func aPatchIsReadByItsFiles() {
    let files = ChatPatch.all(patch, "diff")
    #expect(files.map(\.path) == ["Sources/Queue.swift", "New.sql"])
    #expect(
        files.first?.lines.map(\.text) == [
            "  func finish() {", "-     remove(file)", "- -- and wait", "+     insert(file, at: 0)", "+ // The end"
        ])
    #expect(files.first?.lines.map(\.skips) == [false, false, false, false, true])
    #expect(ChatPatch.all("+ one\n- two", "patch").map(\.path) == [nil])
}

@Test(arguments: [("+ one", "swift"), ("+ one", nil), ("no lines of it", "diff"), ("", "diff")] as [(String, String?)])
func otherCodeIsNoPatch(text: String, language: String?) { #expect(ChatPatch.all(text, language).isEmpty) }

/// A changed line has the colours it has in its file, and a removed one those it had.
@Test @MainActor func changedLinesAreInTheEditorsColours() {
    let lines = [("/* one", DiffLine.Kind.del), ("two */", .del), ("let three = 3", .add)].map {
        ChatDiff.Line(line: .init(kind: $1, text: $0))
    }
    let inked = InkedLines()
    func colors(_ path: String?) -> [Int] {
        inked.words(lines, path).map { words in words.runs.count { $0.foregroundColor != nil } }
    }
    let swift = colors("Queue.swift")
    #expect(swift[1] == 1 && swift.allSatisfy { $0 > 0 })   // "two */" alone is no comment
    #expect(colors("notes.unknown") == [0, 0, 0] && colors(nil) == [0, 0, 0])
}

/// A spreadsheet takes a tab for the next cell, so none is in one.
@Test @MainActor func aTableIsCopiedAsCells() {
    let rows = [["Wait", "Lost files"], ["1\tsec", "3 of\n40"]].map { $0.map { AttributedString($0) } }
    #expect(ChatTable.cells(rows) == "Wait\tLost files\n1 sec\t3 of 40")
}
