import AppKit
import Foundation
import Testing

@testable import AppTestKit
@testable import EditorKit

@Test func itemsStartingWithWhatsTypedComeFirstThenTheRest() {
    let items = ["reduce", "append", "appendAll", "myApp", "aXpXp"].map { CodeEditor.Completion(label: $0, insert: $0) }
    #expect(CompletionFilter.ranked(items, typed: "app").map(\.label) == ["append", "appendAll", "myApp", "aXpXp"])
    #expect(CompletionFilter.ranked(items, typed: "").count == 5)
    #expect(CompletionFilter.ranked(items, typed: "zz").isEmpty)
}

@Test func aSnippetsTextAndStops() {
    let (text, stops) = Snippet.parse("a $1 ${2:two} ${3|x,y|} $1 \\$9 $0")
    #expect(text == "a  two x  $9 ")
    #expect(stops.count == 4)
    #expect(stops[0] == [NSRange(location: 2, length: 0), NSRange(location: 9, length: 0)])   // $1 twice
    #expect(stops[1] == [NSRange(location: 3, length: 3)])
    #expect(stops[3] == [NSRange(location: 13, length: 0)])   // $0 last
    #expect(Snippet.parse("plain").stops.isEmpty)
    #expect(Snippet.parse("${1:outer ${2:in}}").text == "outer in")
}

/// The list changes with each letter typed in the editor, in the rows it has: making them anew took most of a frame.
@MainActor @Test func suggestionsFillTheRowsTheyHave() {
    let list = CompletionList()
    defer { list.close() }
    func show(_ names: [String]) -> [NSView] {
        list.show(names.map { .init(label: $0, insert: $0) }, at: .zero, in: nil)
        list.table.layoutSubtreeIfNeeded()
        return names.indices.compactMap { list.table.view(atColumn: 0, row: $0, makeIfNecessary: false) }
    }
    let first = show(["chat", "change", "char"]), then = show(["character", "chart"])
    #expect(first.count == 3 && then.count == 2 && Set(then).isSubset(of: first))
    let names = then.map { $0.subviews.lazy.compactMap { $0 as? NSTextField }.first?.stringValue }
    #expect(names == ["character", "chart"])
}
