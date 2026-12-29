import AppKit
import Core
import EditorKit
import KelpKit

/// A file whose words are written on in a field (`FileField`). The editor has only the words; the file is read, saved
/// and put together with what others write as in any tab, whole.
extension FileTab {
    /// The file's text as it is here: the editor's, or in a field with the parts of the page around it. Nil until it's
    /// read.
    var text: String? {
        guard let editor else { return nil }
        guard var whole = part else { return editor.text }
        whole.body = editor.text
        return whole.text
    }

    /// Shows the file's new text, with no step for Undo.
    func show(_ text: String) {
        if part != nil { part = TaskText(text) }
        editor?.setText(part?.body ?? text)
        // The editor tells only of typing, and a table with the old rows would write them back.
        csv?.changed()
        svg?.changed()
    }

    /// Makes `edits` to the text `whole`, which is what the tab holds, as one step for Undo. In a field the parts
    /// around the words change without one.
    func put(_ edits: [SameFile.Edit], in whole: String) {
        guard let editor else { return }
        guard part != nil else { return editor.replace(edits.map { ($0.range, $0.text) }) }
        let made = edits.reversed().reduce(whole as NSString) {
            $0.replacingCharacters(in: $1.range, with: $1.text) as NSString
        }
        let now = TaskText(made as String), words = editor.text
        let own = SameFile.merge(base: words, mine: words, disk: now.body, agent: nil)
        part = now
        if own.isEmpty { edited(text ?? "") } else { editor.replace(own.map { ($0.range, $0.text) }) }
    }

    /// Reads the file into `field`. Words typed there before there was a file are kept, under what the file has.
    func read(into field: CodeEditor) async {
        let file: FilesRead.Result
        do { file = try await app.get(FilesRead(path: path)) } catch {
            failure = AppModel.message(error)
            return
        }
        failure = nil
        let split = TaskText(file.text), typed = field.text
        (part, lastSaved, known, pageTitle) = (split, file.text, (file.stamp, file.text), split.title)
        editor = field
        field.onChange = { [weak self] _ in self.map { $0.edited($0.text ?? "") } }
        if typed.isEmpty {
            field.setText(split.body)
        } else if split.body.isEmpty || typed == split.body {
            edited(text ?? "")
        } else {
            let end = NSRange(location: 0, length: 0)
            field.replace([(end, split.body + "\n\n")])   // onChange tells of it
        }
        // What a crash left behind, unless it's what another tab of this file has unsaved now.
        let isOpen = app.workbench.editedFiles.contains { $0.fileURL == url }
        if typed.isEmpty, !isOpen, let kept = backup.text, kept != file.text {
            show(kept)
            edited(kept)
        }
        followDisk()
    }
}
