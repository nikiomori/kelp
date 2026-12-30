import Foundation
import Markdown

/// An agent's answer as the chat view lays it out: Foundation parses the Markdown and says which paragraph, list item,
/// code block or cell each piece of text is in, and this groups the pieces into blocks, top to bottom.
/// Limit: HTML and formulas show as written, and a picture in a table or a heading shows its description.
enum ChatMarkdown {
    enum Block: Equatable, Sendable {
        /// A paragraph, or a heading of that level.
        case text(AttributedString, heading: Int?)
        /// A list's item: its bullet, box or number (nil for its second paragraph on) and how deep the list is, from 1.
        case item(AttributedString, mark: String?, depth: Int)
        /// What is quoted, and which kind of note it is, if it says so.
        case quote([Block], ChatNote?)
        /// A picture in a file: what it shows, and the file as the agent named it. In a list's item it has `mark` when
        /// the item starts with it, and a `depth`, which is 0 outside one.
        case picture(AttributedString, path: String, mark: String?, depth: Int)
        /// `language` is the word it starts with, if it has one.
        case code(String, language: String?)
        case rule
        /// Rows of cells, the first the header.
        case table([[AttributedString]])

        /// The words it shows, for find.
        var words: String {
            switch self {
            case .text(let text, _), .item(let text, _, _), .picture(let text, _, _, _): String(text.characters)
            case .quote(let blocks, _): blocks.map(\.words).joined(separator: "\n")
            case .code(let text, _): text
            case .rule: ""
            case .table(let rows): rows.joined().map { String($0.characters) }.joined(separator: "\n")
            }
        }
        /// Its pieces of text that can name a file. A block of code isn't looked at.
        var texts: [AttributedString] {
            switch self {
            case .text(let text, _), .item(let text, _, _), .picture(let text, _, _, _): [text]
            case .quote(let blocks, _): blocks.flatMap(\.texts)
            case .table(let rows): Array(rows.joined())
            case .code, .rule: []
            }
        }
        /// The files of its pictures.
        var pictures: [String] {
            switch self {
            case .picture(_, let path, _, _): [path]
            case .quote(let blocks, _): blocks.flatMap(\.pictures)
            default: []
            }
        }
    }

    /// The marks of a list's item that is a task.
    static let done = "[x]", open = "[ ]"

    /// `open`: it is still written, so more of it may come.
    static func blocks(_ text: String, open: Bool = false) -> [Block] {
        let text = open ? closed(text) : text
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        let parsed: AttributedString
        do { parsed = try AttributedString(asWritten: text, options: options) } catch {
            return [.text(AttributedString(text), heading: nil)]   // as it was written
        }
        var reader = Reader()
        for run in parsed.runs {
            var piece = AttributedString(parsed[run.range])
            piece.presentationIntent = nil
            reader.add(piece, in: run.presentationIntent?.components ?? [])
        }
        return reader.blocks.map(\.told)
    }

    private struct Reader {
        var blocks: [Block] = []
        /// The block the last piece was in, and the list item and the table's cell: more pieces join them.
        private var last: Int?, item: Int?, cell: Int?, table: Int?, row: Int?
        /// The quote the last piece was in, and the reader of what is in it (one, or none).
        private var quote: Int?, quoted: [Reader] = []

        mutating func add(_ piece: AttributedString, in parts: [PresentationIntent.IntentType]) {
            let leaf = parts.first?.identity
            defer { last = leaf }
            // Limit: a quote in a list's item is that item's text.
            if let outer = parts.lastIndex(where: { $0.kind == .blockQuote }),
                !parts[outer...].contains(where: { if case .listItem = $0.kind { true } else { false } })
            {
                if quote == parts[outer].identity { blocks.removeLast() } else { quoted = [Reader()] }
                quote = parts[outer].identity
                quoted[0].add(piece, in: Array(parts[..<outer]))
                return blocks.append(.quote(quoted[0].blocks, nil))
            }
            if let found = parts.first(where: { if case .table = $0.kind { true } else { false } }) {
                return addCell(piece, parts, table: found.identity)
            }
            if let picture = piece.runs.first?.imageURL { return add(piece, of: picture, parts) }
            if leaf != nil, leaf == last, let block = blocks.last, block.pictures.isEmpty {
                blocks[blocks.count - 1] = Self.joined(block, piece)
                return
            }
            let made = made(piece, parts)
            // The space between two pictures, or after one, isn't a paragraph.
            if leaf != nil, leaf == last, made.words.allSatisfy(\.isWhitespace) { return }
            blocks.append(made)
        }

        /// A picture in a file is a block of its own, under the words before it. One on the web is a link: loading it
        /// would tell its server that the answer was read.
        private mutating func add(
            _ piece: AttributedString, of picture: URL, _ parts: [PresentationIntent.IntentType]
        ) {
            var words = piece
            words.imageURL = nil
            if words.characters.elementsEqual("\u{FFFC}") {   // it has no description
                words = AttributedString(picture.lastPathComponent)
            }
            let onWeb = picture.scheme.map { $0 != "file" } ?? false
            if onWeb, words.link == nil { words.link = picture }
            let inHeading = parts.contains { if case .header = $0.kind { true } else { false } }
            if onWeb || inHeading { return add(words, in: parts) }
            let path = picture.isFileURL ? picture.path : picture.relativePath
            if case .item(_, let mark, let depth) = made(words, parts) {
                blocks.append(.picture(words, path: path, mark: mark, depth: depth))
            } else {
                blocks.append(.picture(words, path: path, mark: nil, depth: 0))
            }
        }

        private mutating func made(_ piece: AttributedString, _ parts: [PresentationIntent.IntentType]) -> Block {
            var heading: Int?, mark: String?, depth = 0, place: Int?
            for part in parts {   // from the text outwards
                switch part.kind {
                case .codeBlock(let hint):
                    return .code(Self.plain(piece), language: hint.flatMap(Self.language))
                case .thematicBreak: return .rule
                case .header(let level): heading = level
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
            return .text(piece, heading: heading)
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
            case .code(let text, let language): .code(text + plain(piece), language: language)
            case .rule, .table, .quote, .picture: block
            }
        }

        private static func plain(_ piece: AttributedString) -> String {
            String(piece.characters).trimmingCharacters(in: .newlines)
        }

        /// The language of a block that starts with `hint`. Cursor shows a file's lines under "4:12:Sources/a.swift".
        private static func language(_ hint: String) -> String? {
            let lines = hint.wholeMatch(of: /\d+:\d+:.*\.(\w+)/)
            return lines.map { String($0.1) } ?? hint.split(separator: " ").first.map(String.init)
        }
    }
}

/// What a quote says it is with "[!NOTE]" and its like at its start, as on GitHub.
enum ChatNote: String, CaseIterable, Sendable {
    case note, tip, important, warning, caution
}

extension ChatMarkdown.Block {
    /// The block with the signs in its text told: a task's box, and what kind of note a quote is.
    /// Limit: a task in a numbered list keeps its signs, beside its number.
    fileprivate var told: Self {
        switch self {
        case .item(let text, "•", let depth):
            for mark in [ChatMarkdown.done, ChatMarkdown.open] {
                if let rest = Self.rest(of: text, after: mark + " ") { return .item(rest, mark: mark, depth: depth) }
            }
            return self
        case .quote(let blocks, _):
            let blocks = blocks.map(\.told)
            guard case .text(let text, nil)? = blocks.first else { return .quote(blocks, nil) }
            for note in ChatNote.allCases {
                guard let rest = Self.rest(of: text, after: "[!\(note.rawValue)]") else { continue }
                guard let start = rest.characters.firstIndex(where: { !$0.isWhitespace }) else {
                    return .quote(Array(blocks.dropFirst()), note)
                }
                guard start > rest.startIndex else { continue }   // a word goes on after it
                return .quote([.text(AttributedString(rest[start...]), heading: nil)] + blocks.dropFirst(), note)
            }
            return .quote(blocks, nil)
        default: return self
        }
    }

    private static func rest(of text: AttributedString, after sign: String) -> AttributedString? {
        text.range(of: sign, options: [.anchored, .caseInsensitive]).map { AttributedString(text[$0.upperBound...]) }
    }
}

extension ChatMarkdown {
    /// Text that is still written, without the marks at its end that aren't whole yet: bold words and code look so from
    /// their first letter on, a link is its words, and an item or a table comes with its first words.
    private static func closed(_ text: String) -> String {
        let fences = text.utf8.split(separator: UInt8(ascii: "\n")).count {
            let start = $0.drop { $0 == UInt8(ascii: " ") }.prefix(3)
            return start.elementsEqual("```".utf8) || start.elementsEqual("~~~".utf8)
        }
        guard fences.isMultiple(of: 2) else { return text }   // it is code
        let start = text.range(of: "\n\n", options: .backwards)?.upperBound ?? text.startIndex
        var last = String(text[start...])
        // A table is one only with the line under its head.
        if let head = last.hasPrefix("|") ? last.startIndex : last.range(of: "\n|")?.lowerBound,
            last[head...].dropFirst().count(where: { $0 == "\n" }) < 2
        {
            last.removeSubrange(head...)
        }
        if let at = last[(last.lastIndex(of: "\n") ?? last.startIndex)...].lastIndex(of: "["),
            unclosed(Array(last[..<at].utf8)).first != "`",
            let link = last[at...].wholeMatch(of: /\[([^\]]*)(\](\([^)]*)?)?/)
        {
            let words = String(link.1)
            last.removeSubrange(at...)
            if last.hasSuffix("!") { last.removeLast() } else { last += words }
        }
        for mark in unclosed(Array(last.utf8)) {
            while last.last?.isWhitespace == true { last.removeLast() }
            if last.hasSuffix(mark) { last.removeLast(mark.count) } else { last += mark }
        }
        // Nothing yet but what a line begins with. Under words, the dash of a list would make a heading of them.
        let line = last.lastIndex(of: "\n") ?? last.startIndex
        if last.utf8.distance(from: line, to: last.endIndex) < 16,
            last[line...].wholeMatch(of: /\s*([-+*=|`~]+|#+|\d+[.)]?)? *\[?[ xX]?\]? */) != nil
        {
            last.removeSubrange(line...)
        }
        return text[..<start] + last
    }

    /// The marks that `text` opens and doesn't close, the inner ones first.
    private static func unclosed(_ text: [UInt8]) -> [String] {
        var isCode = false, one = false, two = false, at = 0
        func isBlank(_ at: Int) -> Bool { at < 0 || at < text.count && " \n".utf8.contains(text[at]) }
        while at < text.count {
            switch text[at] {
            case UInt8(ascii: "\\"): at += 1
            case UInt8(ascii: "`"): isCode.toggle()
            case UInt8(ascii: "*") where !isCode:
                if at + 1 < text.count, text[at + 1] == text[at] {
                    two.toggle()
                    at += 1
                } else if !isBlank(at - 1) || !isBlank(at + 1) {   // else a list's, or one between two words
                    one.toggle()
                }
            default: break
            }
            at += 1
        }
        return [(isCode, "`"), (one, "*"), (two, "**")].filter(\.0).map(\.1)
    }
}
