import AppKit
@preconcurrency import CodeEditLanguages
import CoreBasics
@preconcurrency import SwiftTreeSitter

/// A file's tree-sitter grammar for code drawn outside the editor (a diff's lines), so it colours as the editor does.
/// The text is parsed on any thread, and its captures are coloured by the theme (`CodeEditor.syntaxColors`) on the
/// main thread.
public struct CodeGrammar: Sendable {
    private let language: Language, query: Query
    /// The language, as `LanguageName` takes it.
    public let id: String

    /// The grammar for a file by its name, or nil for a language without one. The first one of a language in a launch
    /// compiles its queries (`GrammarQueries`), so it is best made off the main thread.
    public init?(fileName: String) {
        self.init(CodeLanguage.detectLanguageFrom(url: URL(fileURLWithPath: fileName)))
    }

    /// The grammar for the word a block of code in Markdown starts with: a language or its files' ending ("python",
    /// "py").
    public init?(named word: String) {
        let word = word.lowercased(), name = Self.others[word] ?? word, all = CodeLanguage.allLanguages
        let found =
            all.first { $0.id.rawValue.lowercased() == name || $0.tsName == name }
            ?? all.first { $0.extensions.contains(name) || $0.additionalIdentifiers.contains(name) }
        guard let found else { return nil }
        self.init(found)
    }
    private static let others = [
        "shell": "bash", "zsh": "bash", "console": "bash", "c#": "csharp", "objective-c": "objc", "golang": "go",
        "jsonc": "json", "docker": "dockerfile"
    ]

    private init?(_ lang: CodeLanguage) {
        guard let treeLanguage = lang.language, let highlightQuery = GrammarQueries.of(lang).highlights else {
            return nil
        }
        language = treeLanguage
        query = highlightQuery
        id = [.jsx, .tsx].contains(lang.id) ? lang.id.rawValue : lang.tsName
    }

    /// The capture names in `text` by UTF-16 range, the less specific first, so a later, narrower one wins.
    public func highlights(_ text: String) -> [(range: NSRange, name: String)] {
        let parser = Parser(), string = text as NSString
        guard parser.reads(language), let tree = parser.parse(text) else { return [] }
        // Predicates read pieces by UTF-16 range, as the editor's do, because an NSString is O(1) to cut.
        let piece: SwiftTreeSitter.Predicate.TextProvider = { range, _ in
            NSMaxRange(range) <= string.length ? string.substring(with: range) : nil
        }
        return query.execute(in: tree).resolve(with: .init(textProvider: piece)).highlights().map {
            ($0.range, $0.name)
        }
    }
}

extension CodeGrammar {
    /// The capture names of each of `lines`, which are parsed as one text, by range in that line.
    public func highlights(lines: [String]) -> [[(range: NSRange, name: String)]] {
        var starts: [Int] = [], at = 0
        for line in lines {
            starts.append(at)
            at += line.utf16.count + 1
        }
        var found = Array(repeating: [(range: NSRange, name: String)](), count: lines.count)
        for (range, name) in highlights(lines.joined(separator: "\n")) {
            // The last line that starts at or before the capture, then each line the capture runs into.
            var index = max(0, starts.partitionPoint { $0 <= range.location } - 1)
            while index < lines.count, starts[index] < NSMaxRange(range) {
                let line = NSRange(location: starts[index], length: lines[index].utf16.count)
                let cut = NSIntersectionRange(range, line)
                if cut.length > 0 {
                    found[index].append((NSRange(location: cut.location - line.location, length: cut.length), name))
                }
                index += 1
            }
        }
        return found
    }
}

extension CodeEditor {
    /// The theme's colour for each capture name, as the editor colours it. A name missing here goes by its first part.
    public static var syntaxColors: [String: NSColor] { captureColors(colors) }
}

extension CodeGrammar {
    /// `text` in `font`, coloured as the editor colours it, for a short piece of code shown whole on a card outside the
    /// editor (the statement an agent asks to run): what the grammar doesn't name is the card's text colour. It parses
    /// on the main thread: keep it short.
    @MainActor public func colored(_ text: String, font: NSFont) -> NSAttributedString {
        let colors = CodeEditor.syntaxColors
        let result = NSMutableAttributedString(
            string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        for (range, name) in highlights(text) where NSMaxRange(range) <= result.length {
            guard let color = colors[name] ?? colors[String(name.prefix { $0 != "." })] else { continue }
            result.addAttribute(.foregroundColor, value: color, range: range)
        }
        return result
    }
}
