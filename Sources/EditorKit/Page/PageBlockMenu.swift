import AppKit
import DesignKit
import Markdown

extension PageWriter.Shape {
    /// The kinds a paragraph can be turned into, in the order they're offered.
    public static let offered: [PageWriter.Shape] = [
        .text, .heading(1), .heading(2), .heading(3), .bullet, .number, .box, .quote, .code
    ]

    public var title: String {
        switch self {
        case .text: String(localized: "Text")
        case .heading(1): String(localized: "Heading 1")
        case .heading(2): String(localized: "Heading 2")
        case .heading(3): String(localized: "Heading 3")
        case .heading: String(localized: "Heading")
        case .bullet: String(localized: "Bulleted List")
        case .number: String(localized: "Numbered List")
        case .box: String(localized: "To-do")
        case .quote: String(localized: "Quote")
        case .code: String(localized: "Code")
        }
    }
}

/// What's done with a page's blocks from the app's buttons and commands.
extension CodeEditor {
    /// The kind of the paragraph the selection starts in; nil for what's drawn whole.
    public var shape: PageWriter.Shape? {
        guard showsPage else { return nil }
        return textView.writer.shape(textView.page.map.row(at: selectedRange.location))
    }

    /// Turns the paragraphs selected into another kind.
    public func turn(into shape: PageWriter.Shape) {
        if self.shape == nil { NSSound.beep() }
        textView.make(textView.writer.turn(textView.selectedRange(), into: shape))
        focus()
    }

    /// Puts a table on the empty line the caret is on, or under its block.
    public func addTable() {
        textView.make(textView.writer.addTable(at: NSMaxRange(textView.selectedRange())))
        textView.openAtCaret()
        focus()
    }
}

extension EditorTextView {
    /// What can be done with a block: at its handle, and on a right-click. A right-click in a selection is for all the
    /// blocks it touches.
    func addBlockItems(to menu: NSMenu, for block: ClosedRange<Int>, selected: NSRange? = nil) {
        let writer = writer, was = string, first = writer.shape(block.lowerBound)
        // Its rows are those of the text now: an agent can change the file while the menu is open.
        func change(_ edit: @escaping (PageWriter) -> PageWriter.Edit?) -> @MainActor () -> Void {
            { [weak self] in
                guard let self, string == was, make(edit(writer)) else { return NSSound.beep() }
                // The caret ends after what changed, and typing goes on there.
                setSelectedRange(NSRange(location: NSMaxRange(selectedRange()), length: 0))
                window?.makeFirstResponder(self)
            }
        }
        if isEditable, let first {
            let kinds = NSMenu()
            for shape in PageWriter.Shape.offered {
                let item = kinds.add(shape.title, change { $0.turn(selected ?? $0.turned(block), into: shape) })
                item.state = shape == first ? .on : .off
            }
            menu.add(String(localized: "Turn Into"), submenu: kinds)
        }
        if isEditable {
            menu.add(String(localized: "Duplicate"), change { $0.duplicate(block) })
        }
        menu.add(String(localized: "Copy as Markdown")) { [weak self] in
            self?.pasteboard.clearContents()
            self?.pasteboard.setString(writer.markdown(of: block), forType: .string)
        }
        guard isEditable else { return }
        menu.addItem(.separator())
        let isTable = block.count == 1 && page.map.rows[block.lowerBound].kind == .object(.table)
        menu.add(isTable ? String(localized: "Delete Table") : String(localized: "Delete"), change { $0.remove(block) })
    }

    /// The block a right-click is on, or those selected when it's in the selection.
    func addBlockItems(to menu: NSMenu, at point: NSPoint) {
        if isEditable, let object = editor?.object(at: point), object.row.kind == .object(.table) {
            open(object, at: point)
        }
        guard let row = row(at: point) else { return }
        if isEditable, let cell = cell(at: point) { addCellItems(to: menu, for: cell) }
        let selection = selectedRange(), blocks = writer.blocks(selection)
        let isInside = selection.length > 0 && blocks.contains(row)
        menu.addItem(.separator())
        addBlockItems(to: menu, for: isInside ? blocks : writer.block(row), selected: isInside ? selection : nil)
    }

    /// The row a point is beside, in the text or in its margins; nil under the last one.
    func row(at point: NSPoint) -> Int? {
        guard length > 0, let last = page.map.rows.indices.last else { return nil }
        guard point.y >= textContainerOrigin.y, point.y < extent(page.map.rows[last]).bottom else { return nil }
        return page.map.row(at: characters(in: NSRect(x: 0, y: point.y, width: bounds.width, height: 1)).location)
    }
}
