import AppKit
import Core
import KelpKit
import Quartz
import TerminalKit

/// Quick Look on a path the terminal shows, as in the Finder: the right-click menu's Quick Look, and ⌘Y on the files
/// on screen. macOS's own panel shows the file. A remote project's file is copied from its host first, as ⌘-click does
/// for a picture there.
extension PaneView {
    /// ⌘Y: Quick Look on the files the pane shows, ← and → stepping through them, starting at the path under the
    /// pointer, else at the lowest (the newest). With the panel up, it closes it; a beep when no file is on screen.
    func quickLookUnderPointer() {
        if PathQuickLook.isShown { return PathQuickLook.close() }
        guard let terminal = ghostty, let window else { return NSSound.beep() }
        let words =
            terminal.word(at: terminal.convert(window.mouseLocationOutsideOfEventStream, from: nil))?.texts ?? []
        let screen = terminal.visibleText, cwd = app.session(sessionId)?.currentDir ?? "",
            projects = app.repos.map(\.path)
        Task {
            // It stats files in every project: off the main thread, so a slow volume doesn't stall the window.
            let (files, start) = await Task.detached {
                Self.filesShown(screen, under: words, cwd: cwd, elsewhere: projects)
            }.value
            if !files.isEmpty { return PathQuickLook.show(files.map(URL.init(fileURLWithPath:)), at: start) }
            if words.isEmpty || !quickLook(words) { NSSound.beep() }   // a remote project's file is looked for there
        }
    }

    /// The files the paths on `screen` (a terminal's rows) name, the lowest first, each once, and where to start: at
    /// the file `words` (the word under the pointer) names, else at the first. Files only, not web links.
    nonisolated static func filesShown(
        _ screen: String, under words: [String], cwd: String, elsewhere: [String]
    ) -> (files: [String], start: Int) {
        var seen = Set<String>()
        var files = screen.split(separator: "\n").reversed().flatMap { TerminalCopy.words(in: String($0)) }
            .compactMap { TerminalPaths.resolve($0, cwd: cwd, elsewhere: elsewhere)?.path }
            .filter { seen.insert($0).inserted }
        guard let pointed = words.lazy.compactMap({ TerminalPaths.resolve($0, cwd: cwd, elsewhere: elsewhere) }).first
        else { return (files, 0) }
        if !files.contains(pointed.path) { files.insert(pointed.path, at: 0) }   // a path broken across rows
        return (files, files.firstIndex(of: pointed.path) ?? 0)
    }

    /// Quick Look on the first of `words` (the readings of a word in the terminal) that names a file, which `show`
    /// is given: a file here as it is, a remote project's once copied here. Returns false when none names a file.
    @discardableResult
    func quickLook(_ words: [String], show: @escaping @MainActor (URL) -> Void = PathQuickLook.show) -> Bool {
        let app = app, session = app.session(sessionId), cwd = session?.currentDir ?? "",
            projects = app.repos.map(\.path)
        if let found = words.lazy.compactMap({ TerminalPaths.resolve($0, cwd: cwd, elsewhere: projects) }).first {
            show(URL(fileURLWithPath: found.path))
            return true
        }
        let copied: @MainActor (String, Int?) async -> Void = { path, _ in
            let host = Remotes(home: Paths.root).containing(path)?.remote.host
            if let copy = await HostCopy.fetch(FilesFetch(path: path), from: host, in: app) {
                show(URL(fileURLWithPath: copy))
            }
        }
        return words.contains {
            TerminalPaths.fileOnHost(
                $0, cwd: cwd, folder: session?.shellCommand?.dir, workspace: session?.worktreeId, in: app, then: copied)
        }
    }
}

/// Quick Look's panel on the files a terminal names. It takes the panel each time it shows them, since a list (Files,
/// Tasks) may have had it since.
@MainActor
enum PathQuickLook {
    private static var files: [URL?] = []
    /// How many times files were shown: the last of these looks is the one on screen.
    private(set) static var looks = 0
    private static let source = QuickLookList(urls: { PathQuickLook.files }) { PathQuickLook.closes($0) }

    static var isShown: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    static func show(_ url: URL) { show([url], at: 0) }

    /// Shows `urls`, the one at `index` first. The others may come later (`came`).
    static func show(_ urls: [URL?], at index: Int) {
        guard let panel = QLPreviewPanel.shared() else { return }
        (files, looks) = (urls, looks + 1)
        source.control(panel)
        panel.reloadData()
        panel.currentPreviewItemIndex = index
        panel.makeKeyAndOrderFront(nil)
    }

    /// One of the files of `look` is there now. What is on screen stays as it is, unless it waited for this one.
    /// Returns false once nobody looks any more, or at other files.
    static func came(_ url: URL, at index: Int, of look: Int) -> Bool {
        guard look == looks, isShown, files.indices.contains(index) else { return false }
        files[index] = url
        if let panel = QLPreviewPanel.shared(), panel.currentPreviewItemIndex == index {
            panel.refreshCurrentPreviewItem()
        }
        return true
    }

    static func close() { if isShown { QLPreviewPanel.shared().orderOut(nil) } }

    /// Space in the panel closes it, as in the Finder. Returns whether `event` was that.
    static func closes(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.charactersIgnoringModifiers == " " else { return false }
        close()
        return true
    }
}
