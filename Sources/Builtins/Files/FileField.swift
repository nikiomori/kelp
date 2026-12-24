import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import WorkbenchKit

/// Words written on inside another built-in's page: an editor of its own, whose file a `FileTab` reads and saves. With
/// no file yet the first words make one, and the typing goes on in the same editor meanwhile.
@MainActor @Observable
final class FileField: PageField {
    /// The editor gets keys (⌘B) before the menu does, as in a file's tab.
    let view: NSView = EditorBox(), editor: CodeEditor
    private let app: AppModel, place: PageFieldPlace, tools: PageTools
    private(set) var file: FileTab?
    /// The file being made, and read.
    private(set) var opening: Task<Void, Never>?
    /// Over the words: the bar for lines the person and an agent both changed, or why the file can't be read.
    private let over = NSStackView()
    /// Words that have no file yet, as making one takes a moment or failed.
    private var isDraft = false

    var path: String? { file?.path }
    var isEdited: Bool { file?.isEdited ?? isDraft }

    init(app: AppModel, place: PageFieldPlace) {
        self.app = app
        self.place = place
        let url = URL(fileURLWithPath: place.path ?? place.folder + "/doc.md")
        editor = CodeEditor(field: "", url: url)
        tools = PageTools(editor: editor, url: url, app: app)
        over.orientation = .vertical
        over.setHuggingPriority(.required, for: .vertical)   // no room while it has nothing to say
        view.pin(stacked(over, editor.view))
        view.addSubview(tools.bar)   // over the text, placed by frame
        tools.pictureName = String(localized: "Pasted Image")
        tools.keep = { [weak self] in await self?.keep($0) }
        tools.setUpPage()
        editor.onSelection = { [weak self] in self.map { $0.tools.placeBar(in: $0.view) } }
        editor.onChange = { [weak self] in
            self?.isDraft = !$0.isEmpty
            if !$0.isEmpty { self?.begin() }
        }
        if let path = place.path { made(path) }
    }

    /// Asked for in the middle of the page's own layout, so nothing here may lay the window out.
    func height(at width: CGFloat) -> CGFloat {
        let bars = over.arrangedSubviews.contains { !$0.isHidden } ? over.fittingSize.height : 0
        let words = editor.view
        guard !words.isHidden else { return bars }
        // The words' height follows from their width.
        if words.frame.width != width { words.setFrameSize(NSSize(width: width, height: words.frame.height)) }
        return bars + words.intrinsicContentSize.height
    }

    func fileLine(_ line: Int) -> Int { file?.part?.line(line) ?? line }

    // MARK: The file

    /// The first words, or a picture: their file is made.
    private func begin() {
        guard file == nil, opening == nil else { return }
        opening = Task {
            let made = await place.make()
            guard file == nil else { return }   // it was made some other way meanwhile
            opening = nil
            if let made { self.made(made) }   // else the words stay here, and the next ones try again
        }
    }

    func made(_ path: String) {
        guard file == nil else { return }
        tools.url = URL(fileURLWithPath: path)
        let tab = FileTab(uri: TabURI.file(path), app: app, field: (editor, view))
        file = tab
        follow(tab) { await tab.loading?.value }
    }

    /// Shows what `read` came to: the bar for the file's conflicts, or why it wasn't read.
    private func follow(_ tab: FileTab, _ read: @escaping @MainActor () async -> Void) {
        opening = Task { [self] in
            await read()
            opening = nil
            over.arrangedSubviews.forEach { $0.removeFromSuperview() }
            editor.view.isHidden = tab.failure != nil
            guard let failure = tab.failure else { return over.addArrangedSubview(tab.withConflictBar(editor)) }
            let bar = FailureBar { [weak self] in
                guard let self else { return }
                follow(tab) { await tab.read(into: self.editor) }
            }
            over.addArrangedSubview(bar)
            bar.show(failure)
        }
    }

    /// Keeps a picture with the page, which is made for it if there's none.
    private func keep(_ picture: URL) async -> String? {
        begin()
        await settled()
        guard let path else { return nil }
        return await place.keep(picture.path, path)
    }

    /// Waits for a file on its way.
    private func settled() async { while let opening { await opening.value } }

    // MARK: Saving

    @discardableResult
    func save() async -> Bool {
        if isDraft { begin() }
        await settled()
        return await file?.save() ?? !isDraft
    }

    func close() async -> Bool {
        if isDraft { begin() }
        await settled()
        if let file { return await file.close() }
        guard isDraft else { return true }
        return await confirm(
            String(localized: "Close without saving what you wrote?"),
            detail: String(localized: "The task has no page to keep it on, and one couldn’t be made."),
            action: String(localized: "Close"), destructive: true)
    }

    func discard() {
        isDraft = false
        file?.discard()
    }
}
