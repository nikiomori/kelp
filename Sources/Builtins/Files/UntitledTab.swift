import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import WorkbenchKit

/// The "untitled:<n>" tab: a new file with no name yet, like VS Code's Untitled-1. It stays plain text until it is
/// saved. The first ⌘S asks where to save it and under what name (the extension makes it code; with no extension it
/// becomes .txt), and then the tab belongs to that file. A document a built-in wrote ("untitled:<name>.md",
/// `NewDocument`) opens on its page, with its text already in it.
@MainActor @Observable
final class UntitledTab: SavableTab {
    let uri: String, app: AppModel
    var reopenURI: String? { nil }
    let editor: CodeEditor
    /// The page of a document. nil for a new file.
    private(set) var markdown: MarkdownTab?
    /// What it opened with, which closing it needn't ask about.
    private let written: String
    /// The editor gets keys (⌘D) before the menu does, as in a file's tab.
    let view: NSView = EditorBox()
    let title: String
    var icon: NSImage? { Self.icon(uri, app) }
    /// True when the tab holds text of the user's, until Don't Save.
    private(set) var isEdited = false
    private var discarded = false
    @ObservationIgnored lazy var backup = UnsavedBackup(app: app, uri: uri)
    func discard() {
        discarded = true
        isEdited = false
        backup.drop()
        NewDocument.forget(uri, app)
    }

    /// A document's name. nil for a new file, whose URI has a number.
    private static func document(_ uri: String) -> String? {
        let name = TabURI.body(uri)
        return name.hasSuffix(".md") ? name : nil
    }
    static func title(_ uri: String) -> String {
        document(uri) ?? String(localized: "Untitled-\(TabURI.body(uri))")
    }
    static func icon(_ uri: String, _ app: AppModel) -> NSImage? {
        document(uri).map { app.fileIcons.image($0) } ?? .symbol("doc")
    }

    init(uri: String, app: AppModel) {
        self.uri = uri
        self.app = app
        title = Self.title(uri)
        let url = URL(fileURLWithPath: "/" + (Self.document(uri) ?? "Untitled.txt"))
        written = NewDocument.text(uri, app) ?? ""
        editor = CodeEditor(text: written, url: url)
        editor.view.clipsToBounds = true
        let bar = EditorStatusBar(url: url, language: editor.languageId)
        if Self.document(uri) == nil { view.pin(stacked(editor.view, bar)) } else { showPage(url, bar) }
        bar.show(cursor: editor.cursor)
        let before = editor.onSelection   // a page's selection bar follows the selection too
        editor.onSelection = { [weak bar, weak editor] in
            before?()
            bar?.show(cursor: editor?.cursor)
        }
        editor.onChange = { [weak self] text in
            guard let self, !discarded else { return }
            isEdited = text != written
            if isEdited { backup.keep(text) } else { backup.drop() }
            markdown?.textChanged()
        }
        if let kept = backup.text {   // what a crash left
            editor.setText(kept)
            editor.onChange?(kept)
        }
    }

    /// A document opens on its page, whatever Markdown files open as: it is there to be read.
    private func showPage(_ url: URL, _ bar: EditorStatusBar) {
        let page = MarkdownTab(editor: editor, url: url, app: app)
        markdown = page
        view.pin(stacked(page.view, bar))
        page.attach(bar)
        page.modeSegment = 2
    }

    /// The next free number in this workspace: Untitled-1, Untitled-2…
    static func next(_ app: AppModel) -> String {
        let open = Set(app.workbench.tabURIs)
        return (1...).lazy.map { "untitled:\($0)" }.first { !open.contains($0) } ?? "untitled:1"
    }

    func focus() { editor.focus() }

    func close() async -> Bool {
        guard isEdited else {
            NewDocument.forget(uri, app)
            return true
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save “\(title)”?")
        alert.informativeText = String(
            localized: "It hasn’t been saved yet, so its text will be lost if you don’t save it.")
        alert.addButton(withTitle: String(localized: "Save…"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Don’t Save"))
        switch await runSheet(alert) {
        case .alertFirstButtonReturn: return await save()
        case .alertThirdButtonReturn:
            discard()
            return true
        default: return false
        }
    }

    /// Asks for a name in the workspace's folder, writes the file and puts it in this tab's place.
    @discardableResult
    func save() async -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = proposed
        panel.directoryURL = app.worktree(app.workbench.workspaceId).map { URL(fileURLWithPath: $0.path) }
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if markdown == nil {
            panel.message = String(
                localized: "Name it with an extension for code (main.py, App.swift); without one it’s a .txt file.")
        }
        guard await runSheet(panel) == .OK, var url = panel.url else { return false }
        if url.pathExtension.isEmpty { url.appendPathExtension("txt") }
        // Writes over whatever is there, because the save panel already asked about replacing it.
        let res = await app.tryCall(FilesWrite(path: url.path, text: editor.text, base: nil))
        if let error = res.error {
            Banner.show(String(localized: "Couldn’t save \(url.lastPathComponent): \(error)"), style: .error)
            return false
        }
        backup.drop()
        NewDocument.forget(uri, app)
        app.workbench.replace(uri, with: TabURI.file(url.path))
        return true
    }

    var proposed: String { markdown == nil ? Self.suggestedName(editor.text) ?? title : title }

    /// Returns the name to propose, taken from the first line as VS Code does ("def main():" → "def main()").
    static func suggestedName(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let name = line.components(separatedBy: CharacterSet(charactersIn: "/:\\\"*?<>|")).joined().trimmingCharacters(
            in: .whitespaces)
        return name.isEmpty ? nil : String(name.prefix(40)).trimmingCharacters(in: .whitespaces)
    }
}
