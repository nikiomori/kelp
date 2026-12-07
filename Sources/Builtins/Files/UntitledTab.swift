import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit
import WorkbenchKit

/// The "untitled:<n>" tab: a new file with no name yet, like VS Code's Untitled-1. It stays plain text until it is
/// saved. The first ⌘S asks where to save it and under what name (the extension makes it code; with no extension it
/// becomes .txt), and then the tab belongs to that file.
@MainActor @Observable
final class UntitledTab: SavableTab {
    let uri: String, app: AppModel
    var reopenURI: String? { nil }
    let editor = CodeEditor(text: "", url: URL(fileURLWithPath: "/Untitled.txt"))
    /// The editor gets keys (⌘D) before the menu does, as in a file's tab.
    let view: NSView = EditorBox()
    let title: String
    var icon: NSImage? { .symbol("doc") }
    /// True when the tab holds any text, until Don't Save.
    private(set) var isEdited = false
    private var discarded = false
    @ObservationIgnored private lazy var backup = UnsavedBackup(app: app, uri: uri)
    func discard() {
        discarded = true
        isEdited = false
        backup.drop()
    }

    static func title(_ uri: String) -> String { String(localized: "Untitled-\(TabURI.body(uri))") }

    init(uri: String, app: AppModel) {
        self.uri = uri
        self.app = app
        title = Self.title(uri)
        editor.view.clipsToBounds = true
        let bar = EditorStatusBar(url: URL(fileURLWithPath: "Untitled.txt"), language: editor.languageId)
        bar.show(cursor: editor.cursor)
        view.pin(stacked(editor.view, bar))
        editor.onSelection = { [weak bar, weak editor] in bar?.show(cursor: editor?.cursor) }
        editor.onChange = { [weak self] text in
            guard let self, !discarded else { return }
            if text.isEmpty { backup.drop() } else { backup.keep(text) }
            isEdited = !text.isEmpty
        }
        if let kept = backup.text {   // what a crash left
            editor.setText(kept)
            editor.onChange?(kept)
        }
    }

    /// The next free number in this workspace: Untitled-1, Untitled-2…
    static func next(_ app: AppModel) -> String {
        let open = Set(app.workbench.tabURIs)
        return (1...).lazy.map { "untitled:\($0)" }.first { !open.contains($0) } ?? "untitled:1"
    }

    func focus() { editor.focus() }

    func close() async -> Bool {
        guard isEdited else { return true }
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
        panel.nameFieldStringValue = Self.suggestedName(editor.text) ?? title
        panel.directoryURL = app.worktree(app.workbench.workspaceId).map { URL(fileURLWithPath: $0.path) }
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = String(
            localized: "Name it with an extension for code (main.py, App.swift); without one it’s a .txt file.")
        guard await runSheet(panel) == .OK, var url = panel.url else { return false }
        if url.pathExtension.isEmpty { url.appendPathExtension("txt") }
        // Writes over whatever is there, because the save panel already asked about replacing it.
        let res = await app.tryCall(FilesWrite(path: url.path, text: editor.text, base: nil))
        if let error = res.error {
            Banner.show(String(localized: "Couldn’t save \(url.lastPathComponent): \(error)"), style: .error)
            return false
        }
        backup.drop()
        app.workbench.replace(uri, with: TabURI.file(url.path))
        return true
    }

    /// Returns the name to propose, taken from the first line as VS Code does ("def main():" → "def main()").
    static func suggestedName(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let name = line.components(separatedBy: CharacterSet(charactersIn: "/:\\\"*?<>|")).joined().trimmingCharacters(
            in: .whitespaces)
        return name.isEmpty ? nil : String(name.prefix(40)).trimmingCharacters(in: .whitespaces)
    }
}
