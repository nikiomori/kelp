import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import Markdown

/// What writing Markdown has from the app, in a file's tab (`MarkdownTab`) and in a field on another page (`FileField`):
/// its commands (bold, lists, a table, a heading, a link), and the bar over a selection that has some of them.
/// `PageTools+Page` adds what a page needs: its pictures and its links.
@MainActor
final class PageTools: NSObject {
    let editor: CodeEditor, app: AppModel
    /// The text's file: its links and pictures are relative to it.
    var url: URL { didSet { drawer.folder = url.deletingLastPathComponent() } }
    private(set) lazy var drawer = PageDrawer(folder: url.deletingLastPathComponent())
    /// Copies a picture to where the text's pictures are kept, and returns its path from the text's folder.
    var keep: (URL) async -> String? = { _ in nil }
    /// The name a picture with none gets, without its extension; nil for the file's own with a number.
    var pictureName: String?

    init(editor: CodeEditor, url: URL, app: AppModel) {
        self.editor = editor
        self.url = url
        self.app = app
    }

    // MARK: Commands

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

    // MARK: The bar over a selection

    private(set) lazy var bar = MarkdownSelectionBar(
        target: self,
        items: [
            ("bold", keyed(String(localized: "Bold"), "markdown.bold"), #selector(bold)),
            ("italic", keyed(String(localized: "Italic"), "markdown.italic"), #selector(italic)),
            (
                "chevron.left.forwardslash.chevron.right", keyed(String(localized: "Code"), "markdown.code"),
                #selector(code)
            ),
            ("link", keyed(String(localized: "Link"), "markdown.link"), #selector(link))
        ]
    ) { [weak self] in self?.editor.turn(into: $0) }
    /// A formatting button's tooltip, with its command's key as it stands.
    private func keyed(_ title: String, _ id: String) -> String { app.extensions.hint(title, id) }

    /// Whether a mouse button is held. A test sets its own: the real one is held whenever someone at the Mac clicks.
    var mouseDown: () -> Bool = { NSEvent.pressedMouseButtons != 0 }

    /// Shows the bar over the selection once it's made (not while the mouse is still dragging), and hides it when
    /// there's no selection, or it's not `wanted`. `view` holds the bar and the editor.
    func placeBar(in view: NSView, wanted: Bool = true) {
        guard !mouseDown(), wanted, let selection = editor.selectionRect else {
            if !bar.isHidden { bar.crossfade() }   // it fades away as it came
            return bar.isHidden = true
        }
        bar.show(over: view.convert(selection, from: editor.view), in: view, shape: editor.shape)
    }
}
