import Foundation

/// An agent's answer as the chat view lays it out: Foundation parses the Markdown and says which paragraph, list item,
/// code block or cell each piece of text is in, and this groups the pieces into blocks, top to bottom.
/// Limit: a picture shows its description, and HTML shows as written.
enum ChatMarkdown {
    enum Block: Equatable {
        /// A paragraph, or a heading of that level.
        case text(AttributedString, heading: Int?)
        /// A list's item: its bullet or number (nil for its second paragraph on) and how deep the list is, from 1.
        case item(AttributedString, mark: String?, depth: Int)
        case quote(AttributedString)
        /// `language` is the word it starts with, if it has one.
        case code(String, language: String?)
        case rule
        /// Rows of cells, the first the header.
        case table([[AttributedString]])

        /// The words it shows, for find.
        var words: String {
            switch self {
            case .text(let text, _), .item(let text, _, _), .quote(let text): String(text.characters)
            case .code(let text, _): text
            case .rule: ""
            case .table(let rows): rows.joined().map { String($0.characters) }.joined(separator: "\n")
            }
        }
        /// Its pieces of text that can name a file. A block of code isn't looked at.
        var texts: [AttributedString] {
            switch self {
            case .text(let text, _), .item(let text, _, _), .quote(let text): [text]
            case .table(let rows): Array(rows.joined())
            case .code, .rule: []
            }
        }
    }

    static func blocks(_ text: String) -> [Block] {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        let parsed: AttributedString
        do { parsed = try AttributedString(markdown: text, options: options) } catch {
            return [.text(AttributedString(text), heading: nil)]   // as it was written
        }
        var reader = Reader()
        for run in parsed.runs {
            var piece = AttributedString(parsed[run.range])
            piece.presentationIntent = nil
            reader.add(piece, in: run.presentationIntent?.components ?? [])
        }
        return reader.blocks
    }

    private struct Reader {
        var blocks: [Block] = []
        /// The block the last piece was in, and the list item and the table's cell: more pieces join them.
        private var last: Int?, item: Int?, cell: Int?, table: Int?, row: Int?

        mutating func add(_ piece: AttributedString, in parts: [PresentationIntent.IntentType]) {
            let leaf = parts.first?.identity
            defer { last = leaf }
            if let found = parts.first(where: { if case .table = $0.kind { true } else { false } }) {
                return addCell(piece, parts, table: found.identity)
            }
            if leaf != nil, leaf == last, let block = blocks.popLast() {
                blocks.append(Self.joined(block, piece))
                return
            }
            blocks.append(made(piece, parts))
        }

        private mutating func made(_ piece: AttributedString, _ parts: [PresentationIntent.IntentType]) -> Block {
            var heading: Int?, quoted = false, mark: String?, depth = 0, place: Int?
            for part in parts {   // from the text outwards
                switch part.kind {
                case .codeBlock(let hint):
                    return .code(Self.plain(piece), language: hint?.split(separator: " ").first.map(String.init))
                case .thematicBreak: return .rule
                case .header(let level): heading = level
                case .blockQuote: quoted = true
                case .listItem(let ordinal) where place == nil:
                    place = part.identity
                    mark = "\(ordinal)."
                case .orderedList: depth += 1
                case .unorderedList:
                    if depth == 0 { mark = "•" }
                    depth += 1
                default: break
                }
            }
            if let place {
                defer { item = place }
                return .item(piece, mark: place == item ? nil : mark, depth: depth)
            }
            return quoted ? .quote(piece) : .text(piece, heading: heading)
        }

        private mutating func addCell(
            _ piece: AttributedString, _ parts: [PresentationIntent.IntentType], table found: Int
        ) {
            var rows: [[AttributedString]] = []
            if found == table, case .table(let before)? = blocks.last {
                rows = before
                blocks.removeLast()
            }
            table = found
            let line = parts.first {
                switch $0.kind {
                case .tableRow, .tableHeaderRow: true
                default: false
                }
            }?.identity
            let column = parts.lazy.compactMap { if case .tableCell(let index) = $0.kind { index } else { nil } }.first
            if rows.isEmpty || line != row { rows.append([]) }
            if line == row, cell == parts.first?.identity, let text = rows[rows.count - 1].popLast() {
                rows[rows.count - 1].append(text + piece)
            } else {
                // An empty cell has no text, so nothing says it was there but the next one's column.
                while rows[rows.count - 1].count < column ?? 0 { rows[rows.count - 1].append(AttributedString()) }
                rows[rows.count - 1].append(piece)
            }
            (row, cell) = (line, parts.first?.identity)
            blocks.append(.table(rows))
        }

        private static func joined(_ block: Block, _ piece: AttributedString) -> Block {
            switch block {
            case .text(let text, let heading): .text(text + piece, heading: heading)
            case .item(let text, let mark, let depth): .item(text + piece, mark: mark, depth: depth)
            case .quote(let text): .quote(text + piece)
            case .code(let text, let language): .code(text + plain(piece), language: language)
            case .rule, .table: block
            }
        }

        private static func plain(_ piece: AttributedString) -> String {
            String(piece.characters).trimmingCharacters(in: .newlines)
        }
    }
}
