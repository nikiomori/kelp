import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import UniformTypeIdentifiers
import WorkbenchKit

/// The files that go with the message, as small tiles over its words: a picture as itself, another file by its name.
struct ChatFiles: View {
    @Binding var files: [String]
    let model: ChatModel, field: ChatField.Handle

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Metrics.gapWide) {
                ForEach(files, id: \.self) { path in
                    ChatFileTile(path: path, row: files, model: model) { field.move(path, in: $files) }
                }
            }
        }
        .scrollIndicators(.never)
    }
}

/// One file of a message: a picture as itself, another by its name beside its first page, or beside an icon when macOS
/// draws none. A click opens it in Quick Look, among the others of its `row`.
struct ChatFileTile: View {
    let path: String, row: [String], model: ChatModel
    /// Takes the file off a message being written; nil in one that was sent.
    var remove: (() -> Void)?
    @State private var image: NSImage?
    /// Where a host's file was copied to on this Mac, once it was opened.
    @State private var copy: String?
    private var name: String { (path as NSString).lastPathComponent }
    /// The side of the square a page is in. The icon has the same, so the tile stays as it is when the page comes.
    private static let page = Metrics.rowMenu - 2 * Metrics.gapTight

    var body: some View {
        HStack(spacing: Metrics.gap) {
            face
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
                .accessibilityElement(children: .ignore).accessibilityLabel(name)
                .accessibilityAddTraits(.isButton).accessibilityAction(.default, open)
            if let remove {
                Button(action: remove) { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle(String(localized: "Remove \(name)")))
                    .padding(.trailing, Metrics.gapTight)
            }
        }
        .font(.chat(TextSize.row))
        .frame(height: Metrics.rowMenu)
        .background(Color(nsColor: .fillRest))
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSM, style: .continuous))
        .help(name)
        .contextMenu { if Self.isPicture(path) { PictureMenu { await model.here(path) } } }
        .task(id: copy ?? path) {
            // A host's file has no picture until it was copied here: another file may be at its path on this Mac.
            guard let file = copy ?? (model.host == nil ? path : nil) else { return }
            let drawn = await Self.thumbnail(file)
            if !Task.isCancelled { image = drawn }
        }
    }

    @ViewBuilder private var face: some View {
        if let image, Self.isPicture(path) {
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: Metrics.rowMenu * 1.4, height: Metrics.rowMenu).clipped()
        } else {
            HStack(spacing: Metrics.gap) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit()
                            .border(Color(nsColor: .separatorColor), width: Metrics.hairline)
                    } else {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                    }
                }
                .frame(width: Self.page, height: Self.page)
                Text(verbatim: name).lineLimit(1).truncationMode(.middle).frame(maxWidth: Metrics.settingField)
            }
            .padding(.leading, Metrics.gapTight).padding(.trailing, remove == nil ? Metrics.gapWide : 0)
            .frame(height: Metrics.rowMenu)
        }
    }

    private func open() {
        Task { copy = await model.look(at: path, among: row)?.path ?? copy }
    }

    private nonisolated static func isPicture(_ path: String) -> Bool {
        UTType(filenameExtension: (path as NSString).pathExtension)?.conforms(to: .image) == true
    }

    /// A small copy of a picture, made off the main thread, or a document's first page. nil for any other file: a page
    /// of text that small says no more than the icon.
    private static func thumbnail(_ path: String) async -> NSImage? {
        guard isPicture(path) else {
            guard FilePreviews.kind(path) != nil else { return nil }
            return await FirstPage.picture(of: path, in: CGSize(width: page, height: page))
        }
        let small = await Task.detached { () -> CGImage? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            return CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary)
            }
        }.value
        return small.map { NSImage(cgImage: $0, size: .zero) }
    }
}

// MARK: Taking a file off

extension ChatField.Handle {
    /// Takes a file off the message, or puts it back at `place`: ⌘Z and ⇧⌘Z go between the two.
    func move(_ file: String, to place: Int? = nil, in files: Binding<[String]>) {
        let was = files.wrappedValue.firstIndex(of: file)
        if let was { files.wrappedValue.remove(at: was) }
        if let place { files.wrappedValue.insert(file, at: min(place, files.wrappedValue.count)) }
        prompt?.onUndo { [weak self] in self?.move(file, to: was, in: files) }
    }

    /// ⌫ before the first letter takes the last file off. Held down, it only takes words.
    func takesOff(_ command: Selector, _ files: Binding<[String]>) -> Bool {
        guard command == #selector(NSResponder.deleteBackward(_:)), prompt?.caret == 0, !Builtins.held(),
            let last = files.wrappedValue.last
        else { return false }
        move(last, in: files)
        return true
    }
}

// MARK: Files that are gone

extension ChatModel {
    /// The message without the files that are no longer there. nil the first time, when it only says which, and while
    /// nothing else is in it.
    func withoutGone(_ draft: ChatDraft) async -> ChatDraft? {
        let files = host == nil ? draft.files : []
        // A stat of a file on a slow volume mustn't stall the window.
        let missing = await Task.detached { files.filter { FileManager.default.modified($0) == nil } }.value
        var rest = draft
        rest.files.removeAll(where: missing.contains)
        guard missing.isEmpty || missing == gone && !rest.isEmpty else {
            gone = missing
            return nil
        }
        gone = []
        return rest
    }

    /// Says which files of the message are no longer there, once ↩ found that out.
    func missing(_ draft: ChatDraft) -> String? {
        let missing = gone.filter(draft.files.contains)
        guard !missing.isEmpty else { return nil }
        let names = missing.map { ($0 as NSString).lastPathComponent }.formatted(.list(type: .and))
        var rest = draft
        rest.files.removeAll(where: missing.contains)
        return rest.isEmpty
            ? String(localized: "Can’t find \(names).")
            : String(localized: "Can’t find \(names). ↩ again sends the rest.")
    }
}

// MARK: Opening

extension ChatModel {
    /// The host the agent works on, whose files a message names by their paths there; nil on this Mac.
    var host: String? { session.flatMap { TerminalPaths.host($0.cwd) }?.host }

    /// A message's file on this Mac, a host's once it is copied here. nil for one that is gone.
    func here(_ path: String) async -> URL? {
        guard let host else {
            // A stat of a file on a slow volume mustn't stall the window.
            let isThere = await Task.detached { FileManager.default.modified(path) != nil }.value
            return isThere ? URL(fileURLWithPath: path, isDirectory: false) : nil
        }
        let fetch = FilesFetch(path: path, worktreeId: session?.worktreeId)
        return await HostCopy.fetch(fetch, from: host, in: app).map { URL(fileURLWithPath: $0, isDirectory: false) }
    }

    /// Shows a file in Quick Look, whose arrow keys go through the others of its `row`. A host's comes alone: nobody
    /// asked for the others to be copied. Returns the file on this Mac.
    @discardableResult func look(at path: String, among row: [String]) async -> URL? {
        guard let file = await here(path) else {
            if host == nil { NSSound.beep() }   // a copy that failed has said so
            return nil
        }
        let files = host == nil ? row.map { URL(fileURLWithPath: $0, isDirectory: false) } : [file]
        quickLook(files, files.firstIndex(of: file) ?? 0)
        return file
    }

    /// Opens a link of the agent's as its terminal does.
    func open(_ url: URL) {
        guard let session else { return }
        if url.isFileURL, let line = url.fragment, line.hasPrefix("L"), let workspace = session.worktreeId {
            let file = TabURI.file(url.path(percentEncoded: false), line: Int(line.dropFirst()))
            _ = app.workbench.openBeside(file, in: workspace, of: id)
            return
        }
        PaneView.openLink(
            url, cwd: session.currentDir, elsewhere: app.repos.map(\.path), workspace: session.worktreeId,
            session: id, in: app)
    }

    func fullPath(_ path: String) -> String {
        path.hasPrefix("/") ? path : ((session?.currentDir ?? "/") as NSString).appendingPathComponent(path)
    }

    /// The folder a file is in, from the chat's own ("" for a file right in it).
    func folder(of path: String) -> String {
        let folder = (fullPath(path) as NSString).deletingLastPathComponent
        guard let session, folder != session.cwd else { return "" }
        return Paths.relative(folder, to: session.cwd) ?? (folder as NSString).abbreviatingWithTildeInPath
    }
}
