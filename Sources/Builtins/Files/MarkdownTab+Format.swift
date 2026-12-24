import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import Markdown
import WebKit

/// What Markdown's commands and the bar over a selection do: bold, lists, a table, a heading, a link.
extension MarkdownTab {
    /// Puts a style on the words selected: on the page as they read, in the Markdown by its marks.
    private func toggle(_ style: PageMap.Style, _ format: (String, NSRange) -> (text: String, selection: NSRange)) {
        if editor.showsPage { editor.toggle(style) } else { edit(format) }
    }
    /// Turns the paragraphs selected into a kind, or back into text when that's what they are.
    private func turn(
        _ shape: PageWriter.Shape, _ format: (String, NSRange) -> (text: String, selection: NSRange)
    ) {
        if editor.showsPage { editor.turn(into: editor.shape == shape ? .text : shape) } else { edit(format) }
    }
    private func edit(_ format: (String, NSRange) -> (text: String, selection: NSRange)) {
        let result = format(editor.text, editor.selectedRange)
        editor.apply(text: result.text, selection: result.selection)
        editor.focus()
    }
    @objc func bold() { toggle(.bold, MarkdownFormat.toggleBold) }
    @objc func italic() { toggle(.italic, MarkdownFormat.toggleItalic) }
    @objc func code() { toggle(.code, MarkdownFormat.toggleCode) }
    func bullets() { turn(.bullet, MarkdownFormat.toggleBullet) }
    func numbered() { turn(.number, MarkdownFormat.toggleNumbered) }
    func tasks() { turn(.box, MarkdownFormat.toggleTask) }
    func table() {
        if editor.showsPage { return editor.addTable() }
        edit { MarkdownFormat.insertTable($0, $1, columns: 3, rows: 2) }
    }
    /// Makes the caret's line a heading of `level` (1…3), or text with 0.
    func heading(_ level: Int) {
        turn(level == 0 ? .text : .heading(level)) { MarkdownFormat.heading($0, $1, level: level) }
    }
    @objc func link() {
        if editor.showsPage { return editor.editLink() }
        Task {
            guard let address = await prompt(String(localized: "Insert Link"), "URL", initial: "https://") else {
                return
            }
            edit { MarkdownFormat.makeLink($0, $1, url: address) }
        }
    }
}
