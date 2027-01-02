import AppKit
import DesignKit
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinFiles
@testable import EditorKit
@_spi(Window) @testable import KelpKit

private let twoConflicts = """
    top
    <<<<<<< HEAD
    mine
    =======
    theirs
    >>>>>>> feature
    middle
    <<<<<<< ours
    a
    ||||||| base
    o
    =======
    b
    >>>>>>> theirs
    end

    """

/// Git's blocks, the diff3 one with its base too; markers only where git writes them.
@Test func mergeConflictsAreFoundWhereGitWritesThem() {
    let found = MergeConflict.all(in: twoConflicts)
    #expect(found.count == 2)
    let s = twoConflicts as NSString
    #expect(found.map { s.substring(with: $0.current) } == ["mine\n", "a\n"])
    #expect(found.map { s.substring(with: $0.incoming) } == ["theirs\n", "b\n"])
    #expect(s.substring(with: found[0].whole).hasPrefix("<<<<<<< HEAD\n"))
    #expect(s.substring(with: found[0].whole).hasSuffix(">>>>>>> feature\n"))
    // A Markdown heading's underline, an unfinished block, a longer run of the same letter: none is a conflict.
    #expect(MergeConflict.all(in: "Title\n=======\n").isEmpty)
    #expect(MergeConflict.all(in: "<<<<<<< HEAD\nmine\n=======\ntheirs\n").isEmpty)
    #expect(MergeConflict.all(in: "<<<<<<<< x\na\n=======\nb\n>>>>>>> y\n").isEmpty)
    #expect(MergeConflict.all(in: "plain text\n").isEmpty)
}

@Test func aConflictResolvesToEitherSideOrBoth() {
    let first = MergeConflict.all(in: twoConflicts)[0]
    #expect(first.resolving(twoConflicts, keeping: .current).hasPrefix("top\nmine\nmiddle\n"))
    #expect(first.resolving(twoConflicts, keeping: .incoming).hasPrefix("top\ntheirs\nmiddle\n"))
    #expect(first.resolving(twoConflicts, keeping: .both).hasPrefix("top\nmine\ntheirs\nmiddle\n"))
}

/// The bar over the file: one conflict accepted at a time, each undoable; hidden once none is left.
@MainActor @Test func theConflictBarResolvesOneAtATime() {
    let e = CodeEditor(text: twoConflicts, url: URL(fileURLWithPath: "/t.txt"))
    let bar = ConflictBar(editor: e)
    #expect(!bar.bar.isHidden)
    let buttons = bar.bar.allSubviews(of: TextButton.self)
    buttons.first { $0.title == "Accept Incoming" }.map(click)
    #expect(e.text.hasPrefix("top\ntheirs\nmiddle\n<<<<<<< ours"))
    #expect(!bar.bar.isHidden)
    buttons.first { $0.title == "Accept Both" }.map(click)
    #expect(e.text == "top\ntheirs\nmiddle\na\nb\nend\n")
    #expect(bar.bar.isHidden)
    e.textView.undoManager?.undo()
    bar.refresh()
    #expect(e.text.contains("||||||| base") && !bar.bar.isHidden)
}

/// Next goes to the line a conflict starts on, whichever way the file ends its lines.
@MainActor @Test(arguments: ["\n", "\r\n"]) func nextGoesToTheConflictsLine(ending: String) {
    let text = twoConflicts.replacingOccurrences(of: "\n", with: ending)
    let e = CodeEditor(text: text, url: URL(fileURLWithPath: "/t.txt"))
    let bar = ConflictBar(editor: e)
    let starts = MergeConflict.all(in: e.text).map(\.whole.location)
    #expect(starts.count == 2)
    for start in starts {
        bar.step(1)
        #expect(e.selectedRange.location == start)
    }
}

/// A keystroke reads the file for conflicts again only when there are some, or it could make a marker line: a marker's
/// character or a line break in it, or a line it left within its first eight characters (they tell a marker) that now
/// reads as one. Typing at the start of an ordinary line reads nothing more than that line.
@MainActor @Test func aKeystrokeLooksForConflictsOnlyWhereItCouldMakeOne() {
    let text = "let a\n<<<<<<< ours\n" as NSString
    for (piece, at, marks) in [
        ((location: 20, column: 20, removed: "", inserted: "a"), 2, false),
        ((location: 20, column: 20, removed: "", inserted: "="), 2, true),
        ((location: 20, column: 20, removed: "\r\n", inserted: ""), 2, true),
        ((location: 3, column: 3, removed: "x", inserted: ""), 3, false),   // in "let a"
        ((location: 0, column: 0, removed: "x", inserted: ""), 6, true),   // "x<<<<<<< ours" lost its x
        ((location: 9, column: 9, removed: "", inserted: "s"), 15, false)   // past the eighth character
    ] as [(CodeEditor.EditPiece, Int, Bool)] {
        #expect(ConflictBar.couldMark(piece, in: text, at: at) == marks, "\(piece)")
    }
    let e = CodeEditor(
        text: "x<<<<<<< ours\nmine\n=======\ntheirs\n>>>>>>> feature\n", url: URL(fileURLWithPath: "/c.txt"))
    let bar = ConflictBar(editor: e)
    #expect(bar.bar.isHidden && bar.bar.subviews.isEmpty)   // its parts are made for the first conflict
    e.textView.replace([NSRange(location: 49, length: 0)], with: ["s"])   // "features": nothing to look for
    bar.edited(e.lastEdit)
    #expect(bar.bar.isHidden)
    e.textView.replace([NSRange(location: 0, length: 1)], with: [""])   // the x before the marker goes: a conflict
    bar.edited(e.lastEdit)
    #expect(!bar.bar.isHidden)
    // Two carets: what the upper one took out moves the lower one's line up, and it is still found there.
    let two = CodeEditor(
        text: String(repeating: "a", count: 30) + "\nx<<<<<<< ours\nmine\n=======\ntheirs\n>>>>>>> f\n",
        url: URL(fileURLWithPath: "/d.txt"))
    let twoBar = ConflictBar(editor: two)
    two.textView.replace([NSRange(location: 0, length: 30), NSRange(location: 31, length: 1)], with: ["", ""])
    twoBar.edited(two.lastEdit)
    #expect(!twoBar.bar.isHidden)
}
