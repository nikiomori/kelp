@preconcurrency import CodeEditLanguages
import Foundation
import SwiftTreeSitter
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinFiles
@testable import BuiltinGit
@testable import EditorKit
@_spi(Window) @testable import KelpKit

/// The grammars that have no highlight query aren't in the app; the languages that colour keep theirs.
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
@Test func everyLinkedGrammarColours() {
    let unused = CodeLanguage.allLanguages.filter {
        $0.language != nil && GrammarQueries.of($0).highlights == nil
    }
    #expect(unused.map(\.tsName) == [])
}

/// One bracket a grammar doesn't know would lose the others their colours, so its query asks for just those it takes.
@Test func aGrammarIsAskedForTheBracketsItHas() {
    for language in CodeLanguage.allLanguages {
        guard let grammar = language.language else { continue }
        let taken = ["(", ")", "[", "]", "{", "}"].filter {
            (try? Query(language: grammar, data: Data("\"\($0)\" @bracket".utf8))) != nil
        }
        #expect((GrammarQueries.of(language).brackets?.patternCount ?? 0) == taken.count, "\(language.tsName)")
    }
}

extension AppOfItsOwn {
    /// The first file of a language in a launch compiles its queries, which held the window for 0.15 s with Swift's: a
    /// diff, a file and a block of Markdown have them made off the main thread. Each is in a language no other test
    /// shows, as another editor could ask for the same queries meanwhile.
    @Test func aLanguagesFirstFileCompilesOffTheMainThread() async throws {
        GrammarQueries.all.withLock { $0 = [:] }   // as at launch
        let rig = try await AppRig(files: ["a.lua": "local a = 1\n"])
        defer { rig.done() }
        try rig.write("a.lua", "local a = 2\n")
        let diff = DiffViewController(app: rig.app)
        rig.show(diff, 900, 700)
        diff.show(worktree: rig.workspace.id)
        await diff.load()
        #expect(!diff.syntax.isEmpty && !GrammarQueries.of(.lua).onMain)

        for (name, text, language) in [
            ("b.zig", "const a = 1;\n", CodeLanguage.zig), ("c.md", "# A\n\n```dart\nvar a = 1;\n```\n", .dart)
        ] {
            try rig.write(name, text)
            let tab = FileTab(uri: TabURI.file(rig.workspace.path + "/" + name), app: rig.app)
            await tab.loading?.value
            #expect(tab.editor?.highlighter != nil && !GrammarQueries.of(language).onMain, "\(name)")
        }
    }
}
