import AppKit
import Core
import DesignKit
import EditorKit

/// A CSV file shown as a table (the tables dashboards, charts and For Each Row read), on the shared grid (`RowsGrid`):
/// a cell changed, a row added or deleted, changes that much of the file's text (`CSVText`), which saves as any file
/// does, and ⌘Z takes it back; a column's head sorts the rows shown, not the file. Table and Text in the status bar
/// switch to the text and back, as Markdown's modes do. Text changed elsewhere (the agent, the text itself) draws it
/// again. ⌘F looks through the table (`RowsFind`), or the text with its own find. A file that is only read shows as a
/// table that is.
@MainActor
final class CSVGrid: NSObject, NSMenuDelegate {
    let view: NSView
    /// Table or Text, for the tab's status bar.
    let modes = CapsuleSegments(
        labels: [String(localized: "Table"), String(localized: "Text")], name: String(localized: "Show As"))
    let grid: RowsGrid
    private let finder: RowsFind
    /// How many rows the file has, the names not counted, for the tab's status bar while the table shows.
    let count = EditorStatusBar.fact("")
    /// Called with whether the text is shown, for the tab's status bar: a table has no caret and no indentation.
    var onEditing: ((Bool) -> Void)?
    private let editor: CodeEditor, tabs: Bool
    /// The text as the table last read it, which knows where each row is.
    private var file = CSVText("")
    /// Whether the text changed elsewhere since, while a cell was typed in: the table takes it in once that is left.
    private var behind = false
    private var writing = false
    /// The read of a file that can't be changed here, off the main thread.
    private(set) var reading: Task<Void, Never>?
    private let wait = LoadingView()

    /// Whether the file at `path` is a table, by its name.
    static func shows(_ path: String) -> Bool { ["csv", "tsv"].contains((path as NSString).pathExtension.lowercased()) }

    init(editor: CodeEditor, path: String) {
        self.editor = editor
        let box = TableOrText(editor)
        view = box
        tabs = path.lowercased().hasSuffix(".tsv")
        grid = RowsGrid(autosave: "csv:" + path, editable: editor.isEditable)
        finder = RowsFind(grid)
        super.init()
        box.csv = self
        grid.onEdit = { [weak self] in self?.typed($0, row: $1, column: $2, was: $3) }
        grid.onLeave = { [weak self] in self?.catchUp() }
        grid.onRows = { [weak self] in self?.rowsChanged() }
        grid.table.onDelete = { [weak self] in self?.deleteRows(self?.grid.table.selectedRowIndexes ?? []) }
        grid.table.menu = NSMenu()
        grid.table.menu?.delegate = self
        modes.selectedSegment = 0
        modes.target = self
        modes.action = #selector(modeChosen)
        wait.place(in: grid.area)
        show(grid.area)
        read()
    }

    private func show(_ shown: NSView) {
        view.subviews.forEach { $0.removeFromSuperview() }
        view.pin(shown)
    }

    /// Gives the keys to what shows, the table or the text, unless something in the table has them already: a cell
    /// typed in, the find card.
    func focus() {
        if modes.selectedSegment == 1 { return editor.focus() }
        guard let window = view.window, (window.firstResponder as? NSView)?.isDescendant(of: view) != true else {
            return
        }
        window.makeFirstResponder(grid.table)
    }

    /// Edit › Find's items over the table; the text answers them itself.
    func find(_ action: NSFindPanelAction?) { if modes.selectedSegment == 0 { finder.perform(action) } }

    private func rowsChanged() {
        let rows = max(0, grid.rows.count - 1)
        count.stringValue = rows == 1 ? String(localized: "1 row") : String(localized: "\(rows) rows")
        finder.lookAgain()
    }

    /// The file's text changed: drawn again, unless the table changed it, or isn't shown (it's read when it is).
    func changed() {
        guard !writing, modes.selectedSegment == 0 else { return }
        behind = grid.isTyping
        if !behind { read() }
    }

    /// Reads the text into the table. A file that can't be changed here may be 50 MB long (3 s), so it's read off the
    /// main thread; one that can is read at once, as a cell's change must find its row where the table has it.
    private func read() {
        behind = false
        reading?.cancel()
        let text = editor.text, tabs = tabs
        guard !editor.isEditable else { return take(CSVText(text, tabs: tabs)) }
        wait.wait(String(localized: "Reading the file…"))
        reading = Task { [weak self] in
            let file = await Task.detached { CSVText(text, tabs: tabs) }.value
            guard !Task.isCancelled else { return }
            self?.wait.show(nil)
            self?.take(file)
        }
    }

    private func take(_ file: CSVText) {
        self.file = file
        grid.show(file.rows)
    }

    // MARK: changes

    /// Keeps what is being typed in a cell, before the file is saved or closed.
    func commit() { grid.commit() }

    /// Puts what was typed in a cell into the file. When the text changed elsewhere meanwhile, the row is looked for
    /// there as it `was`.
    /// Limit: a row someone else changed at the same time isn't found: theirs stays, and the typing is dropped with a
    /// beep.
    private func typed(_ value: String, row: Int, column: Int, was: [String]) {
        if behind { file = CSVText(editor.text, tabs: tabs) }
        let isThere = file.rows.indices.contains(row) && file.rows[row] == was
        guard let at = isThere ? row : file.rows.firstIndex(of: was) else { return NSSound.beep() }
        if let edit = file.set(value, row: at, column: column, in: editor.text) { write([edit]) }
    }

    /// A cell was left: what changed elsewhere meanwhile is taken in, once the keys are where they go next.
    private func catchUp() {
        if behind { Task { [weak self] in if self?.behind == true { self?.changed() } } }
    }

    private func write(_ edits: [CSVText.Edit]) {
        writing = true
        defer { writing = false }
        editor.replace(edits)
    }

    private func addRow() {
        grid.commit()
        guard !behind, let edit = file.add(in: editor.text) else { return NSSound.beep() }
        grid.addRow()
        write([edit])
    }

    private func deleteRows(_ shown: IndexSet) {
        guard editor.isEditable, !shown.isEmpty else { return }
        let gone = IndexSet(shown.compactMap { grid.order.indices.contains($0) ? grid.order[$0] : nil })
        grid.commit()
        guard !behind else { return NSSound.beep() }
        grid.delete(shown: shown)
        write(file.delete(gone, in: editor.text))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard editor.isEditable else { return }
        menu.add(String(localized: "Add Row")) { [weak self] in self?.addRow() }
        let clicked = grid.table.clickedRow
        guard clicked >= 0 else { return }
        let rows = grid.table.selectedRowIndexes.contains(clicked) ? grid.table.selectedRowIndexes : [clicked]
        menu.add(rows.count > 1 ? String(localized: "Delete Rows") : String(localized: "Delete Row"), key: "\u{8}") {
            [weak self] in self?.deleteRows(rows)
        }.keyEquivalentModifierMask = []   // ⌫, as the table takes it
    }

    @objc func modeChosen() {
        grid.commit()
        onEditing?(modes.selectedSegment == 1)
        if modes.selectedSegment == 1 {
            show(editor.view)
        } else {
            show(grid.area)
            read()
        }
        focus()
    }
}

/// Holds the table or the text: ⌘Z in either takes back the last change of the file, and Edit › Find reaches the table.
private final class TableOrText: NSView {
    private weak var editor: CodeEditor?
    weak var csv: CSVGrid?
    init(_ editor: CodeEditor) {
        self.editor = editor
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var undoManager: UndoManager? { editor?.undoManager ?? super.undoManager }

    @objc func performFindPanelAction(_ sender: Any?) {
        csv?.find(NSFindPanelAction(rawValue: UInt((sender as? NSMenuItem)?.tag ?? 1)))
    }

    /// ⌘F, ⌘G and ⇧⌘G with a cell typed in, handled before the menu, because the menu's items would go to the cell's
    /// field editor, a text view too, whose find panel is off. By key code, as `findStep`.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask), step = event.findStep
        let isFind = event.type == .keyDown && event.keyCode == 3 && mods == .command
        guard let csv, csv.grid.isTyping, isFind || step != nil else {
            return super.performKeyEquivalent(with: event)
        }
        csv.find(isFind ? .showFindPanel : step == true ? .next : .previous)
        return true
    }
}
