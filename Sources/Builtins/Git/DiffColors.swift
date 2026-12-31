import AppKit
import Core
import EditorKit

/// A diff's code coloured by the editor's tree-sitter grammars, so it reads like the file. Each file's old side (its
/// unchanged and removed lines) and new side (its unchanged and added lines) is parsed once as one text, then cut per
/// line. The hunks are pieces of the file, not all of it, and tree-sitter makes the best of that, as it does of a
/// file being typed. A side past `limit`, a language without a grammar, and lines opened between changes show plain.
enum DiffColors {
    struct Span: Sendable, Equatable {
        let range: NSRange
        let name: String
    }
    /// The most characters a side may have. The rows wait for the colours, and past this the parse would hold them up
    /// (200 K takes about 0.3 s in a debug build, off the main thread).
    static let limit = 200_000

    /// A line's key: a removed line is keyed by its old number, the others by their new one.
    static func key(_ file: Int, _ diffLine: DiffLine) -> String? {
        diffLine.kind == .del ? diffLine.oldLine.map { "\(file):o:\($0)" } : diffLine.newLine.map { "\(file):n:\($0)" }
    }

    /// The grammar of each file that has one, on any thread.
    static func grammars(_ diffs: [FileDiff]) -> [Int: CodeGrammar] {
        var byExt: [String: CodeGrammar?] = [:], out: [Int: CodeGrammar] = [:]
        for (index, diff) in diffs.enumerated() where !diff.binary && !diff.hunks.isEmpty {
            let name = (diff.path as NSString).lastPathComponent, ext = (name as NSString).pathExtension
            let grammar = byExt[ext] ?? CodeGrammar(fileName: name)
            if !ext.isEmpty { byExt[ext] = grammar }   // "Makefile" and "Dockerfile" go by the name
            out[index] = grammar
        }
        return out
    }

    /// Every line's captures by `key`, on any thread. A line longer than `Highlighter.maxColored` is left out, so its
    /// cell stays one colour.
    static func spans(_ diffs: [FileDiff], grammars: [Int: CodeGrammar]) -> [String: [Span]] {
        var out: [String: [Span]] = [:]
        for (fileIndex, fileGrammar) in grammars where diffs.indices.contains(fileIndex) {
            let lines = diffs[fileIndex].hunks.flatMap(\.lines)
            for side in [DiffLine.Kind.del, .add] {
                let shown = lines.filter { $0.kind == .context || $0.kind == side }
                for (k, v) in spans(of: shown, file: fileIndex, keep: side, grammar: fileGrammar) { out[k] = v }
            }
        }
        return out
    }

    /// Parses one side's lines as one text and cuts the captures at line ends. Unchanged lines are kept from the new
    /// side only.
    private static func spans(of lines: [DiffLine], file: Int, keep side: DiffLine.Kind, grammar: CodeGrammar)
        -> [String: [Span]]
    {
        guard !lines.isEmpty, lines.reduce(0, { $0 + $1.text.utf16.count + 1 }) <= limit else { return [:] }
        var out: [String: [Span]] = [:]
        // A line with no captures is still marked as coloured by the grammar (all plain), so no regex runs for it.
        for (line, spans) in zip(lines, grammar.highlights(lines: lines.map(\.text))) {
            guard line.kind == side || side == .add && line.kind == .context, let lineKey = key(file, line) else {
                continue
            }
            let isColored = line.text.utf16.count <= Highlighter.maxColored
            out[lineKey] = isColored ? spans.map { Span(range: $0.range, name: $0.name) } : []
        }
        return out
    }
}
