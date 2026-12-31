import Foundation

extension ChatMarkdown.Block {
    /// The block with each of its `texts` changed, in their order.
    func mapped(_ change: (AttributedString) -> AttributedString) -> Self {
        switch self {
        case .text(let text, let heading): .text(change(text), heading: heading)
        case .item(let text, let mark, let depth): .item(change(text), mark: mark, depth: depth)
        case .quote(let blocks, let note): .quote(blocks.map { $0.mapped(change) }, note)
        case .picture(let text, let path, let mark, let depth):
            .picture(change(text), path: path, mark: mark, depth: depth)
        case .table(let rows): .table(rows.map { $0.map(change) })
        case .code, .rule: self
        }
    }

    /// Where it stands in a list.
    fileprivate var place: (mark: String?, depth: Int)? {
        switch self {
        case .item(_, let mark, let depth): (mark, depth)
        case .picture(_, _, let mark, let depth) where depth > 0: (mark, depth)
        default: nil
        }
    }
}

extension ChatMarkdown {
    /// `blocks` as Markdown, for the clipboard and a document: an answer that was translated has no source of its own.
    static func source(_ blocks: [Block]) -> String {
        var text = "", before: Block?
        for block in blocks {
            if let before { text += goesOn(before, block) ? "\n" : "\n\n" }
            text += source(block)
            before = block
        }
        return text
    }

    /// Whether two blocks are items of one list, or of a list inside it. Bullets and numbers side by side are two.
    static func goesOn(_ before: Block, _ block: Block) -> Bool {
        guard let above = before.place, let place = block.place, let mark = place.mark else { return false }
        guard let last = above.mark, above.depth == place.depth else { return true }
        return last.hasSuffix(".") == mark.hasSuffix(".")
    }

    private static func source(_ block: Block) -> String {
        switch block {
        case .text(let text, let heading):
            (heading.map { String(repeating: "#", count: $0) + " " } ?? "") + inline(text)
        case .item(let text, let mark, let depth):
            String(repeating: "    ", count: depth - 1) + sign(mark)
                + inline(text).replacing("\n", with: "\n" + String(repeating: "    ", count: depth - 1) + sign(nil))
        case .quote(let blocks, let note):
            ((note.map { "[!\($0.rawValue.uppercased())]\n" } ?? "") + source(blocks)).components(separatedBy: "\n")
                .map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n")
        case .picture(let text, let path, let mark, let depth):
            (depth == 0 ? "" : String(repeating: "    ", count: depth - 1) + sign(mark))
                + "![\(String(text.characters))](<\(path)>)"
        case .code(let text, let language): fenced(text, language)
        case .rule: "---"
        case .table(let rows):
            rows.enumerated().map { index, row in
                let line = "| " + row.map { inline($0).replacing("|", with: "\\|") }.joined(separator: " | ") + " |"
                return index == 0 ? line + "\n|" + String(repeating: " --- |", count: row.count) : line
            }.joined(separator: "\n")
        }
    }

    private static func sign(_ mark: String?) -> String {
        switch mark {
        case nil: "    "
        case "•": "- "
        case done, open: "- \(mark ?? "") "
        case let number?: number + " "
        }
    }

    /// A mark goes on over the pieces that share it, as `**a ****`b`**` isn't one bold text.
    /// Limit: words that look like a mark, as a line that starts with "1986.", aren't escaped.
    private static func inline(_ text: AttributedString) -> String {
        var made = "", open: [String] = []   // how each mark that is open ends
        for run in text.runs {
            let (marks, words) = marked(String(text[run.range].characters), run)
            let kept = open.prefix { marks.contains($0) }.count
            made = closed(made, open[kept...])
            open.removeSubrange(kept...)
            let space = words.prefix(while: \.isWhitespace)
            let new = space.count == words.count ? [] : marks.filter { !open.contains($0) }
            made += space + new.map { $0.hasPrefix("]") ? "[" : $0 }.joined() + words.dropFirst(space.count)
            open += new
        }
        return closed(made, open[...])
    }

    private static func marked(_ words: String, _ run: AttributedString.Runs.Run) -> ([String], String) {
        if run[ChatFormula.self] != nil { return ([], words) }
        let intent = run.inlinePresentationIntent ?? []
        let marks = [
            intent.contains(.strikethrough) ? "~~" : nil, intent.contains(.stronglyEmphasized) ? "**" : nil,
            intent.contains(.emphasized) ? "*" : nil, run.link.map { "](\($0.absoluteString))" }
        ]
        guard intent.contains(.code) else { return (marks.compactMap(\.self), words.replacing("\n", with: "  \n")) }
        let ticks = ticks(words, least: 1), space = words.hasPrefix("`") || words.hasSuffix("`") ? " " : ""
        return (marks.compactMap(\.self), ticks + space + words + space + ticks)
    }

    /// `text` with `marks` ended before the space at its end: after one they would be no marks.
    private static func closed(_ text: String, _ marks: ArraySlice<String>) -> String {
        let end = text.lastIndex { !$0.isWhitespace }.map { text.index(after: $0) } ?? text.startIndex
        return text[..<end] + marks.reversed().joined() + text[end...]
    }

    /// `text` as a block of code.
    static func fenced(_ text: String, _ language: String? = nil) -> String {
        let ticks = ticks(text, least: 3)
        return "\(ticks)\(language ?? "")\n\(text)\n\(ticks)"
    }

    /// More backticks than any row of them in `code`, so that none in it ends it.
    private static func ticks(_ code: String, least: Int) -> String {
        String(repeating: "`", count: max(least, (code.split { $0 != "`" }.map(\.count).max() ?? 0) + 1))
    }
}
