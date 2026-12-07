import AppKit
import Core
import KelpKit
import Quartz

/// Quick Look on a path the terminal shows, as in the Finder: the right-click menu's Quick Look, and ⌘Y on the path
/// under the pointer. macOS's own panel shows the file. A remote project's file is copied from its host first, as
/// ⌘-click does for a picture there.
extension PaneView {
    /// ⌘Y: Quick Look on the path under the pointer, or, with the panel up, closes it; a beep when no path is there.
    func quickLookUnderPointer() {
        if PathQuickLook.isShown { return PathQuickLook.close() }
        guard let terminal = ghostty, let window,
            let word = terminal.word(at: terminal.convert(window.mouseLocationOutsideOfEventStream, from: nil)),
            quickLook(word.texts)
        else { return NSSound.beep() }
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
            TerminalPaths.fileOnHost($0, cwd: cwd, workspace: session?.worktreeId, in: app, then: copied)
        }
    }
}

/// Quick Look's panel on one file a terminal names. It takes the panel each time it shows a file, since a list (Files,
/// Tasks) may have had it since.
@MainActor
enum PathQuickLook {
    private static var file: URL?
    private static let source = QuickLookList(url: { PathQuickLook.file }) { PathQuickLook.closes($0) }

    static var isShown: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    static func show(_ url: URL) {
        guard let panel = QLPreviewPanel.shared() else { return }
        file = url
        source.control(panel)
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    static func close() { if isShown { QLPreviewPanel.shared().orderOut(nil) } }

    /// Space in the panel closes it, as in the Finder. Returns whether `event` was that.
    static func closes(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.charactersIgnoringModifiers == " " else { return false }
        close()
        return true
    }
}
