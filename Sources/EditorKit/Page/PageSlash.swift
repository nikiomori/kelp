import AppKit
import DesignKit
import Markdown

/// "/" on an empty line of a page: the blocks it can have, in the list completions show in, with its keys. The letters
/// typed after the slash narrow it, and stay as they are when nothing is taken.
@MainActor
final class PageSlash {
    private enum Choice { case add(PageWriter.Addition), picture }
    private typealias Row = (title: String, icon: String, mark: String, choice: Choice)

    private lazy var list: CompletionList = {
        let list = CompletionList(.blocks)
        list.onAccept = { [weak self] in self?.accept($0) }
        return list
    }()
    /// Where the slash is, until the caret leaves its line or Esc is pressed.
    private var start: Int?
    private(set) var isOpen = false
    var items: [CodeEditor.Completion] { isOpen ? list.items : [] }
    private weak var text: EditorTextView?

    init(_ text: EditorTextView) { self.text = text }

    /// The slash was typed: nothing opens unless it's all its line has.
    func typed() {
        guard let text, text.isEditable else { return }
        let at = text.selectedRange().location - 1, row = text.page.map.rows[text.page.map.row(at: max(0, at))]
        guard row.kind == .text, row.text == NSRange(location: at, length: 1) else { return }
        start = at
        refresh()
    }

    /// Narrows the list to the letters typed, or closes it.
    func refresh() {
        guard let start, let text else { return }
        guard let typed = typedRange else { return close() }
        let words = (text.string as NSString).substring(with: typed).dropFirst()
        let found = words.first == " " ? [] : CompletionFilter.ranked(Self.all(text), typed: String(words))
        isOpen = !found.isEmpty
        guard isOpen else { return list.close() }
        let caret = text.convert(text.caretRect(at: start), to: nil)
        list.show(found, at: text.window?.convertToScreen(caret) ?? caret, in: text.window)
    }

    func close() {
        guard start != nil else { return }
        start = nil
        isOpen = false
        list.close()
    }

    /// The slash and the letters after it, while they're all their line has and the caret is after them.
    private var typedRange: NSRange? {
        guard let start, let text, start < text.length else { return nil }
        let caret = text.selectedRange(), row = text.page.map.rows[text.page.map.row(at: start)]
        guard caret.length == 0, row.kind == .text, row.text.location == start, NSMaxRange(row.text) == caret.location,
            (text.string as NSString).character(at: start) == 47
        else { return nil }
        return row.text
    }

    /// Whether the list took the key.
    func handle(_ command: Selector) -> Bool {
        guard isOpen else { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)): list.move(by: -1)
        case #selector(NSResponder.moveDown(_:)): list.move(by: 1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if let selected = list.selected { accept(selected) }
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }

    private func accept(_ item: CodeEditor.Completion) {
        guard let text, let typed = typedRange, let row = Self.rows.first(where: { $0.title == item.label }) else {
            return close()
        }
        close()
        switch row.choice {
        case .add(let what):
            text.make(text.writer.add(what, over: typed))
            if what == .table { text.openAtCaret() }
        case .picture:
            text.make(text.writer.add(.shape(.text), over: typed))
            text.addPictures([.choose])
        }
    }

    // MARK: What it offers

    private static func all(_ text: EditorTextView) -> [CodeEditor.Completion] {
        let hasPictures = text.editor?.savePicture != nil
        return rows.filter { row in if case .picture = row.choice { hasPictures } else { true } }.map {
            CodeEditor.Completion(label: $0.title, detail: $0.mark, insert: "", kind: $0.icon)
        }
    }

    /// Their marks at the right are what can be typed instead.
    private static let rows: [Row] =
        PageWriter.Shape.offered.map { shape in
            let (icon, mark) = look(shape)
            return (shape.title, icon, mark, .add(.shape(shape)))
        } + [
            (String(localized: "Table"), "tablecells", "", .add(.table)),
            (String(localized: "Picture…"), "photo", "", .picture),
            (String(localized: "Divider"), "minus", "---", .add(.rule))
        ]

    private static func look(_ shape: PageWriter.Shape) -> (icon: String, mark: String) {
        switch shape {
        case .text: ("T", "")
        case .heading(let level): ("H\(level)", String(repeating: "#", count: level))
        case .bullet: ("list.bullet", "-")
        case .number: ("list.number", "1.")
        case .box: ("checklist", "[]")
        case .quote: ("text.quote", ">")
        case .code: ("chevron.left.forwardslash.chevron.right", "```")
        }
    }
}
