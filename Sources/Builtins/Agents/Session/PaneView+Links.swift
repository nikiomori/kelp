import AppKit
import Core
import DesignKit
import KelpKit
import TerminalKit
import WorkbenchKit

/// Opens the links a terminal prints: a page as a tab or in the browser, a file as a tab, and a remote project's
/// local page through its forwarded port.
extension PaneView {
    /// Opens a link ⌘-clicked in the terminal. Local pages open as a browser tab. Other pages open beside the chat
    /// while a page is in sight there, or when the link leads to words on its page (`Workbench.takes(link:)`), and else
    /// in the default browser. ⌥ swaps the two. Files open as a tab, with ⌥ or without. Another app's link opens once
    /// the user says so (`PreviewLinks.openInApp`). Nothing else opens, because a program prints these links (OSC 8 can
    /// hide the target behind any text), and an app or a .command file would run. A link without a scheme is a path
    /// from `cwd`, or from another project (`TerminalPaths.resolve`). Such a path is one Ghostty found in the text
    /// ("banner/x.html"), or an agent's Markdown link to its own file.
    /// A file opens in the pane on the right of `sid`'s (`Workbench.open(_:rightOf:)`).
    static func openLink(
        _ url: URL, cwd: String, elsewhere: [String], workspace wid: String? = nil, session sid: String? = nil,
        in app: AppModel
    ) {
        if let chat = AgentActions(app).chat(linked: url.absoluteString) {
            return app.workbench.focus(session: chat.id)
        }
        if url.scheme == nil {
            let path = url.path(percentEncoded: false)
            if !TerminalPaths.open(
                path, cwd: cwd, elsewhere: elsewhere, workspace: wid, session: sid, flags: NSEvent.modifierFlags,
                in: app)
            {
                Banner.show(
                    String(
                        localized:
                            "No file “\(path)” in \((cwd as NSString).abbreviatingWithTildeInPath) or your other projects."
                    ))
            }
            return
        }
        if url.isFileURL, TerminalPaths.host(cwd) == nil,
            let dir = TerminalPaths.folder(url.path(percentEncoded: false), cwd: cwd)
        {
            return TerminalPaths.openFolder(dir, flags: NSEvent.modifierFlags, in: app)
        }
        // A file link a program on a remote project's host printed (OSC 8) names the host's file.
        if url.isFileURL,
            TerminalPaths.openOnHost(url.path(percentEncoded: false), cwd: cwd, workspace: wid, session: sid, in: app)
        {
            return
        }
        let option = NSEvent.modifierFlags.contains(.option)
        switch PreviewLinks.target(url) {
        case .web(let link):
            let local = url.host == "localhost" || url.host == "127.0.0.1"
            guard local else {
                let beside = app.workbench.takes(link: link)
                if beside == option {
                    PreviewLinks.openOutside(url)
                } else if beside {
                    app.workbench.follow(link: link, of: sid)
                } else {
                    app.workbench.open(link, split: .right)
                }
                return
            }
            Task {
                guard let here = await PreviewLinks.hostLink(link, in: wid, app) else { return }
                if option {
                    URL(string: here).map(PreviewLinks.openOutside)
                } else {
                    app.workbench.open(here, split: .right)
                }
            }
        case .file(let path): app.workbench.open(TabURI.file(path), split: .right, rightOf: sid)
        case .mail: PreviewLinks.openOutside(url)
        case .refused: Task { await PreviewLinks.openInApp(url, in: app) }   // another app's link asks first
        }
    }

    /// On a link under the pointer, Open Link and Copy Link head the right-click menu; on a path, Open, Quick Look,
    /// Show in Finder and Copy Path; on a folder, Show in Files (one in the project on screen), Show in Finder and
    /// Copy Path. Open does what ⌘-click does, Quick Look what ⌘Y does. On a path a remote
    /// project's terminal printed, Open, Quick Look and Copy Path, its path on the host: the file is copied here to
    /// open, as ⌘-click and ⌘Y do there, so it isn't in the Finder. Elsewhere the menu stays as it is. `words`: the
    /// readings of the word under the pointer (`GhosttyTerminalView.word(at:)`).
    func addLinkItems(to menu: NSMenu, words: [String]) {
        let session = app.session(sessionId), app = app, projects = app.repos.map(\.path), sid = sessionId
        let cwd = session?.currentDir ?? "", wid = session?.worktreeId
        let addQuickLook = { [weak self] in
            let look = menu.add(String(localized: "Quick Look")) { self?.quickLook(words) }
            app.extensions.showKey("terminal.quickLook", on: look)
        }
        if let url = words.lazy.compactMap(Self.link).first {
            menu.add(String(localized: "Open Link")) {
                Self.openLink(url, cwd: cwd, elsewhere: projects, workspace: wid, session: sid, in: app)
            }
            menu.add(String(localized: "Copy Link")) { copyText(url.absoluteString) }
        } else if let found = words.lazy.compactMap({ TerminalPaths.resolve($0, cwd: cwd, elsewhere: projects) })
            .first
        {
            menu.add(String(localized: "Open")) {
                app.workbench.open(TabURI.file(found.path, line: found.line), rightOf: sid)
            }
            addQuickLook()
            menu.add(String(localized: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: found.path)])
            }
            menu.add(String(localized: "Copy Path")) { copyText(found.path) }
        } else if TerminalPaths.host(cwd) == nil,
            let dir = words.lazy.compactMap({ TerminalPaths.folder($0, cwd: cwd, elsewhere: projects) }).first
        {
            if TerminalPaths.inside(dir, app.worktree(app.workbench.workspaceId)?.path) {
                menu.add(String(localized: "Show in Files")) { app.workbench.reveal(dir, inPanel: "files") }
            }
            menu.add(String(localized: "Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: dir)])
            }
            menu.add(String(localized: "Copy Path")) { copyText(dir) }
        } else if wid != nil, let onHost = Self.hostPath(words, cwd: cwd, folder: session?.shellCommand?.dir) {
            let folder = session?.shellCommand?.dir
            menu.add(String(localized: "Open")) {
                _ = TerminalPaths.openOnHost(
                    onHost.word, cwd: cwd, folder: folder, workspace: wid, session: sid, in: app)
            }
            addQuickLook()
            menu.add(String(localized: "Copy Path")) { copyText(onHost.path) }
        } else {
            return
        }
        menu.addItem(.separator())
    }

    /// ⌘-click on a path the terminal printed (`GhosttyTerminalView.onOpenPath`) opens it (`TerminalPaths.open`), and
    /// ⇧⌘-click previews it in Quick Look, as ⌘Y does, on this Mac and on a host; `show` is given the file to preview.
    func openPath(
        _ token: String, _ flags: NSEvent.ModifierFlags,
        show: @escaping @MainActor (URL) -> Void = PathQuickLook.show
    ) -> Bool {
        if let chat = AgentActions(app).chat(linked: token) {
            app.workbench.focus(session: chat.id)
            return true
        }
        if flags.contains(.shift) { return quickLook([token], show: show) }
        let session = app.session(sessionId)
        return TerminalPaths.open(
            token, cwd: session?.currentDir ?? "", elsewhere: app.repos.map(\.path), workspace: session?.worktreeId,
            folder: session?.shellCommand?.dir, session: sessionId, flags: flags, in: app)
    }

    /// The first of `words` that names a path in a remote project's terminal (`cwd`, the project's folder here), and
    /// its path on the host, a relative one read from `folder`, the shell's folder there (`TerminalPaths.inFolder`);
    /// nil on this Mac, and for a word that isn't a path.
    static func hostPath(_ words: [String], cwd: String, folder: String? = nil) -> (word: String, path: String)? {
        guard let remote = TerminalPaths.host(cwd) else { return nil }
        for word in words {
            for reading in [TerminalPaths.inFolder(word, folder), word].compactMap({ $0 }) {
                if let inProject = TerminalPaths.onHost(reading, root: remote.path) {
                    return (word, remote.path + "/" + inProject.path)
                }
                if let full = TerminalPaths.elsewhere(reading) { return (word, full.path) }
            }
        }
        return nil
    }

    /// The web address in a word of the terminal, without the punctuation that ends a sentence after it. A file:// link
    /// is a path.
    nonisolated static func link(_ word: String) -> URL? {
        var text = word
        while let last = text.last, ".,:;!?'\"".contains(last) { text.removeLast() }
        guard text.contains("://"), !text.hasPrefix("file://"), let url = URL(string: text), url.host != nil else {
            return nil
        }
        return url
    }

    /// Reset Terminal: Ghostty forgets what a program left behind (its modes, colours, the other screen), then the
    /// program in front is asked to draw its screen again. The session runs on.
    func resetTerminal() {
        guard ghostty?.perform(action: "reset") == true else { return }
        app.notify { [sessionId] in SessionRedraw(id: sessionId) }
    }
}
