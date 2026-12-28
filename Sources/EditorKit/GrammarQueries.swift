@preconcurrency import CodeEditLanguages
import Foundation
@preconcurrency import SwiftTreeSitter
import os

/// The tree-sitter queries that colour a language, compiled once a launch by whichever thread asks first; another one
/// asking for the same language waits for them. Swift's take 0.1 s, so a file's tab (`CodeEditor.prepare`) and a diff
/// ask off the main thread before they show any code.
struct GrammarQueries: Sendable {
    let highlights: Query?, brackets: Query?
    /// Whether the main thread compiled them (for tests).
    let onMain = Thread.isMainThread

    static let all = OSAllocatedUnfairLock<[TreeSitterLanguage: OSAllocatedUnfairLock<GrammarQueries?>]>(
        initialState: [:])

    static func of(_ language: CodeLanguage) -> GrammarQueries {
        // A lock for each language, so a short one's never waits for Swift's.
        let own = all.withLock { all in
            let own = all[language.id] ?? .init(initialState: nil)
            all[language.id] = own
            return own
        }
        return own.withLock { made in
            let queries = made ?? GrammarQueries(language)
            made = queries
            return queries
        }
    }

    private init(_ language: CodeLanguage) {
        highlights = TreeSitterModel.shared.query(for: language.id)
        brackets = language.language.flatMap(Self.brackets)
    }

    /// The query for the brackets the grammar has: one it doesn't know would make it refuse them all.
    private static func brackets(_ language: Language) -> Query? {
        let symbols = Set((0..<language.symbolCount).compactMap(language.symbolName(for:)))
        let tokens = ["(", ")", "[", "]", "{", "}"].filter(symbols.contains).map { "\"\($0)\" @bracket" }
        return try? Query(language: language, data: Data(tokens.joined(separator: "\n").utf8))
    }
}

extension CodeEditor {
    /// Compiles what colours `text`, off the main thread: its own language's queries, and those of the languages inside
    /// it. A tab waits for this before it makes the editor, so the code still comes up in its colours, and the window
    /// isn't held meanwhile.
    public nonisolated static func prepare(_ text: String, url: URL) async {
        await Task.detached {
            let language = CodeLanguage.detectLanguageFrom(url: url, prefixBuffer: String(text.prefix(200)))
            for language in [language] + inside(language, text) { _ = GrammarQueries.of(language) }
        }.value
    }

    /// The languages inside `text`: a page's scripts and styles, and the blocks of a Markdown file, by the word after
    /// their fence.
    private nonisolated static func inside(_ language: CodeLanguage, _ text: String) -> [CodeLanguage] {
        var names: Set<String> = []
        if language.id == .html { names = ["javascript", "css"] }
        if language.id == .markdown {
            names = ["markdown-inline"]
            for block in text.components(separatedBy: "```").dropFirst() {
                names.insert(String(block.prefix { !$0.isWhitespace }))
            }
        }
        return names.compactMap(SyntaxHighlighter.language(named:))
    }
}
