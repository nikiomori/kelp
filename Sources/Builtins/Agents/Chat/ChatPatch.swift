import Core
import DesignKit
import EditorKit
import SwiftUI

/// The changed lines of one file, as an answer has them in a block of code.
struct ChatPatch: Equatable {
    var path: String?
    var lines: [ChatDiff.Line] = []

    /// The files of a block in `language`, with what git writes over their lines left out. Empty for any other code.
    static func all(_ text: String, _ language: String?) -> [ChatPatch] {
        guard ["diff", "patch"].contains(language?.lowercased()) else { return [] }
        let written = text.components(separatedBy: "\n")
        var all = [ChatPatch()], skips = false, isHead = true
        for (index, line) in written.enumerated() {
            let named = line.hasPrefix("--- ") && written.dropFirst(index + 1).first?.hasPrefix("+++ ") == true
            if line.hasPrefix("diff --git ") || named {   // a removed "-- a comment" begins the same way
                if all.last?.lines.isEmpty == false { all.append(ChatPatch()) }
                isHead = true
                if named { all[all.count - 1].path = path(line) }
            } else if isHead, line.hasPrefix("+++ ") {
                all[all.count - 1].path = path(line) ?? all.last?.path
                isHead = false
            } else if line.hasPrefix("@@") {
                skips = all.last?.lines.isEmpty == false
                isHead = false
            } else if let sign = line.first ?? Optional(" "), !isHead || "+- ".contains(sign) {
                let kind: DiffLine.Kind = sign == "+" ? .add : sign == "-" ? .del : .context
                let text = "+- ".contains(sign) ? String(line.dropFirst()) : line
                all[all.count - 1].lines.append(.init(line: DiffLine(kind: kind, text: text), skips: skips))
                (skips, isHead) = (false, false)
            }
        }
        all.removeAll { $0.lines.isEmpty }
        return all.contains { $0.lines.contains { $0.line.kind != .context } } ? all : []
    }

    /// "+++ b/Sources/Queue.swift\t2026-12-31", or nil for "/dev/null".
    private static func path(_ line: String) -> String? {
        let name = line.dropFirst(4).prefix { $0 != "\t" }
        let path = name.hasPrefix("a/") || name.hasPrefix("b/") ? name.dropFirst(2) : name
        return path == "/dev/null" ? nil : String(path)
    }
}

/// Changed lines in the editor's colours, kept while they are drawn again.
@MainActor final class InkedLines {
    private var of: (lines: [ChatDiff.Line], path: String?, colors: [String: NSColor])?
    private var made: [AttributedString] = []

    func words(_ lines: [ChatDiff.Line], _ path: String?) -> [AttributedString] {
        let colors = CodeEditor.syntaxColors
        if let of, of.lines == lines, of.path == path, of.colors == colors { return made }
        of = (lines, path, colors)
        made = lines.map { AttributedString($0.text) }
        guard let path, lines.reduce(0, { $0 + $1.line.text.utf16.count }) <= ChatCode.Inked.longest,
            let grammar = CodeGrammar(fileName: (path as NSString).lastPathComponent)
        else { return made }
        // Each side is parsed as the file it was: before the change, and after it.
        for side in [DiffLine.Kind.del, .add] {
            let own = lines.indices.filter { [side, .context].contains(lines[$0].line.kind) }
            for (index, found) in zip(own, grammar.highlights(lines: own.map { lines[$0].line.text })) {
                guard side == .add || lines[index].line.kind == .del else { continue }
                for (range, name) in found {   // after the sign and its space
                    let range = NSRange(location: range.location + 2, length: range.length)
                    guard let color = colors[name] ?? colors[String(name.prefix { $0 != "." })],
                        let range = Range(range, in: made[index])
                    else { continue }
                    made[index][range].foregroundColor = Color(nsColor: color)
                }
            }
        }
        return made
    }
}
