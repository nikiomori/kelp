@preconcurrency import CodeEditLanguages
import Foundation
import Testing

@testable import EditorKit

/// The grammars that have no highlight query aren't in the app; the languages that colour keep theirs.
@MainActor
@Test(arguments: [
    ("Nat.agda", false), ("run.jl", false), ("tool.pl", false), ("top.v", false), ("App.swift", true),
    ("Main.kt", true), ("tool.py", true), ("Main.hs", true), ("lib.ml", true)
])
func onlyTheGrammarsThatColourAreLinked(file: String, linked: Bool) {
    let language = CodeLanguage.detectLanguageFrom(url: URL(fileURLWithPath: file))
    #expect((language.language != nil) == linked)
    #expect((CodeGrammar(fileName: file) != nil) == linked)
}

/// Every grammar Kelp links has a query to colour with: one without would be dead weight (left-out.c).
@MainActor @Test func everyLinkedGrammarColours() {
    let unused = CodeLanguage.allLanguages.filter {
        $0.language != nil && TreeSitterModel.shared.query(for: $0.id) == nil
    }
    #expect(unused.map(\.tsName) == [])
}
