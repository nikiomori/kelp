import Foundation

extension ChatMarkdown.Block {
    /// The block with each of its `texts` changed, in their order.
    func mapped(_ change: (AttributedString) -> AttributedString) -> Self {
        switch self {
        case .text(let text, let heading): .text(change(text), heading: heading)
        case .item(let text, let mark, let depth): .item(change(text), mark: mark, depth: depth)
        case .quote(let text): .quote(change(text))
        case .table(let rows): .table(rows.map { $0.map(change) })
        case .code, .rule: self
        }
    }
}

extension ChatMarkdown {
    /// `blocks` as Markdown, for the clipboard: an answer that was translated has no source of its own.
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
    private static func goesOn(_ before: Block, _ block: Block) -> Bool {
        guard case .item(_, _, let above) = before, case .item(_, let mark?, let depth) = block else { return false }
        guard case .item(_, let last?, _) = before, above == depth else { return true }
        return (last == "•") == (mark == "•")
    }

    private static func source(_ block: Block) -> String {
        switch block {
        case .text(let text, let heading):
            (heading.map { String(repeating: "#", count: $0) + " " } ?? "") + inline(text)
        case .item(let text, let mark, let depth):
            String(repeating: "    ", count: depth - 1) + (mark.map { $0 == "•" ? "- " : $0 + " " } ?? "   ")
                + inline(text)
        case .quote(let text): "> " + inline(text).replacingOccurrences(of: "\n", with: "\n> ")
        case .code(let text, let language): "```\(language ?? "")\n\(text)\n```"
        case .rule: "---"
        case .table(let rows):
            rows.enumerated().map { index, row in
                let line = "| " + row.map(inline).joined(separator: " | ") + " |"
                return index == 0 ? line + "\n|" + String(repeating: " --- |", count: row.count) : line
            }.joined(separator: "\n")
        }
    }

    private static func inline(_ text: AttributedString) -> String {
        text.runs.map { run in
            var words = String(text[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) { words = "`\(words)`" }
            if intent.contains(.emphasized) { words = "*\(words)*" }
            if intent.contains(.stronglyEmphasized) { words = "**\(words)**" }
            if intent.contains(.strikethrough) { words = "~~\(words)~~" }
            return run.link.map { "[\(words)](\($0.absoluteString))" } ?? words
        }.joined()
    }
}
