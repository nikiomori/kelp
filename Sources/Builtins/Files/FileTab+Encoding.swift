import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit

/// A text file that isn't UTF-8. It opens to read only, and the status bar names its encoding. Convert to UTF-8 there
/// writes it as the text it shows and makes the tab an ordinary one, and until that click nothing here writes the file.
extension FileTab {
    /// Reads the file at `path` as UTF-8, or else as text in the encoding it has. A file that isn't text by its ending
    /// is left for its preview (`FilePreviews`).
    static func text(of path: String, app: AppModel) async throws -> FilesDecode.Result {
        do {
            let file = try await app.get(FilesRead(path: path))
            return .init(text: file.text, stamp: file.stamp, encoding: .utf8, isWhole: true)
        } catch let error where Unopenable(error) == .binary && FilePreviews.kind(path) == nil {
            return try await app.get(FilesDecode(path: path))
        }
    }

    /// Whether the file is a copy Kelp made to show: of a host's file, of a version out of git, or of one in an
    /// archive. It is only read, as an edit would reach the copy alone.
    var isCopy: Bool {
        RemoteHost.copied(path) != nil || GitPicture.version(at: path) != nil || ArchiveCopies.origin(path) != nil
    }

    /// Whether `text`, just read, can be changed here.
    func canChange(_ text: String) -> Bool { !inPage && other == nil && !isCopy && CodeEditor.canEdit(text) }

    /// Names the file's encoding in the status bar, with the button that converts it. There is no button for a file
    /// something would be lost of, nor for one that isn't changed here anyway (in a page, or a copy).
    func showEncoding() {
        statusBar?.show(encoding: other?.encoding.title)
        guard other?.isWhole == true, !inPage, !isCopy else {
            statusBar?.show(actions: [])
            return
        }
        let convert = EditorStatusBar.button(String(localized: "Convert to UTF-8")) { [weak self] in
            Task { await self?.convert() }
        }
        statusBar?.show(actions: [convert])
    }

    /// Takes a new version of the file, as it was just read. It may have another encoding than the version before it,
    /// and then the tab is read only from here on, or an ordinary one again.
    private func take(_ file: FilesDecode.Result) {
        known = (file.stamp, file.text)
        if other != nil || !file.isUTF8 { turn(to: file) }
        apply(.present(file.text))
    }

    private func turn(to file: FilesDecode.Result) {
        other = file.isUTF8 ? nil : file
        showEncoding()
        let editable = canChange(file.text)
        statusBar?.show(readOnly: !editable)
        // It is read only for another reason now, which the bar doesn't say.
        if other == nil, !editable, !inPage { sayReadOnly() }
        guard let editor, editor.isEditable != editable else { return }
        editor.isEditable = editable
        csv?.editableChanged()
        takeBackUnsaved()
    }

    /// Takes back the unsaved text a crash left behind. While the file is only read here, that text waits in the store:
    /// an edited tab would be saved, over a file nobody converted.
    func takeBackUnsaved() {
        guard other == nil, let editor, let kept = backup.text else { return }
        if kept == lastSaved {
            backup.drop()
        } else {
            editor.setText(kept)
            edited(kept)
        }
    }

    /// Handles what reading the version `now` of the file gave (`diskChanged`).
    func took(_ read: Result<FilesDecode.Result, Error>, at now: FileStamp) {
        reading = false
        switch read {
        case .success(let file):
            if !file.isUTF8 { csv?.commit() }   // what is typed in a cell is an edit too
            if !file.isUTF8, isEdited || isField {
                known = (file.stamp, nil)
                apply(.present(nil))   // the user is asked, as for a file that is no longer text
            } else {
                take(file)
            }
        case .failure(let error) where Unopenable(error) == .binary && other == nil:
            known = (now, nil)
            apply(.present(nil))   // the user is asked, as for a file that is no longer text
        case .failure: break   // the file is too big now (a log), a pipe, or gone; the tab keeps its text
        }
        catchUp()
    }

    /// Reads the file again for a version pushed while it was read or written.
    func catchUp() {
        guard readAgain else { return }
        readAgain = false
        diskChanged()
    }

    /// Writes the file as UTF-8, with its line breaks as they are, and makes the tab an ordinary one. A version saved
    /// since the file was read isn't written over: the tab shows it, to be converted in its turn.
    func convert() async {
        guard let file = other, file.isWhole, !writing else { return }
        writing = true
        let (written, error) = await app.tryCall(FilesWrite(path: path, text: file.text, base: file.stamp))
        writing = false
        if let error { Banner.show(String(localized: "Couldn’t save \(title): \(error)"), style: .error) }
        if let stamp = written?.stamp {
            take(.init(text: file.text, stamp: stamp, encoding: .utf8, isWhole: true))
            changeBars?.refresh()
        } else if written?.missing == true {
            apply(.missing)
            Banner.show(String(localized: "“\(title)” was moved or deleted"))
        } else if let newer = written?.conflict {
            await readNewer(newer.stamp)
        }
        catchUp()
    }

    /// Shows the version that was saved before the file could be converted, and says so.
    private func readNewer(_ stamp: FileStamp) async {
        reading = true
        do {
            let file = try await Self.text(of: path, app: app)
            took(.success(file), at: stamp)
            Banner.show(String(localized: "\(title) changed on disk, so it was read again."))
        } catch {
            took(.failure(error), at: stamp)
            Banner.show(String(localized: "Couldn’t read \(title): \(AppModel.message(error))"), style: .error)
        }
    }
}

extension TextEncoding {
    /// The encoding's name in the status bar. A standard's own name is the same in every language.
    var title: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf16LittleEndian, .utf16BigEndian: "UTF-16"
        case .utf32LittleEndian, .utf32BigEndian: "UTF-32"
        case .windowsCyrillic: String(localized: "Windows Cyrillic")
        case .windowsLatin: String(localized: "Windows Latin")
        case .koi8: "KOI8-R"
        case .shiftJIS: "Shift JIS"
        case .gb18030: "GB 18030"
        }
    }
}
