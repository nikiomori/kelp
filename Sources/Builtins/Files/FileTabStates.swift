import AppKit
import Core
import DesignKit
import EditorKit
import KelpKit

/// The views a file tab shows besides its text: the frame round a file that isn't text, the question whether to trust
/// the project's code, the merge conflicts bar, and the way out when the file is gone.
extension FileTab {
    /// Returns `preview` in the frame code has: the file's folders over it, and under it the bar that says what the
    /// file is (`FollowedPreview.bar`).
    static func frame(
        _ preview: FollowedPreview, of path: String, in root: String, inPage: Bool, app: AppModel
    ) -> NSView {
        guard !inPage else { return stacked(preview.view, preview.bar) }
        return stacked(crumbs(of: path, in: root, app: app), preview.view, preview.bar)
    }

    /// The folders of a file that has no editor.
    static func crumbs(of path: String, in root: String, app: AppModel) -> Breadcrumbs {
        let inside = FileHome.project(of: path, in: app.worktrees).map { $0.worktree.path + "/" + $0.file } ?? path
        return Breadcrumbs(app: app, path: inside, root: root)
    }

    /// Returns the breadcrumbs with the trust question (`TrustBar`) under them. The question stays hidden while the
    /// project doesn't need to be asked.
    func withTrustBar(_ crumbs: NSView) -> NSView {
        guard !remote, !inPage else { return crumbs }   // a remote file gets no language server here
        let app = self.app
        let trust = TrustBar.make(
            project: (root as NSString).lastPathComponent,
            notNow: { [weak self] in self.map { LSPManager.of(app).notNow($0.root) } },
            trust: { [weak self] in self?.trustProject() })
        trust.isHidden = true
        track(owner: self) { [weak self] in
            self.map { LSPManager.of(app).asks($0.root, $0.language) } ?? false
        } changed: { [weak self, weak trust] asks in
            guard let trust, trust.isHidden == asks else { return }
            // It comes and goes as a dissolve over the tab, the code moving with it, not in one frame.
            self?.view.crossfade(asks ? Motion.base : Motion.fast)
            trust.isHidden = !asks
        }
        return bars(crumbs, trust)
    }

    /// Trusts the file's project to run its language servers and formatters, as the trust bar's Trust does.
    func trustProject() {
        Task { [app, root] in await LSPManager.of(app).trust(root) }
    }

    /// Returns the merge conflicts bar shown over `editor`. Its label follows the caret.
    func withConflictBar(_ editor: CodeEditor) -> NSView {
        let conflictBar = ConflictBar(editor: editor)
        conflicts = conflictBar
        let before = editor.onSelection
        editor.onSelection = { [weak conflictBar] in
            before?()
            conflictBar?.caretMoved()
        }
        return conflictBar.bar
    }

    /// Returns the view for a file that was moved or deleted. It offers a way out of the tab, and a way to the Files
    /// panel, where the file was.
    func missing() -> NSView {
        let app = self.app, uri = self.uri
        let close = ClosureButton(title: String(localized: "Close Tab")) { app.workbench.closeTab(uri: uri) }
        let files = ClosureButton(title: String(localized: "Show in Files")) { app.workbench.showPanel("files") }
        let container = NSView(), empty = EmptyStateView()
        empty.place(in: container)
        empty.showError(
            String(localized: "File Not Found"), text: String(localized: "It was moved or deleted."),
            buttons: [close, files])
        return container
    }

    /// Returns what the tab says instead of the text when the daemon refuses to read the file (`files.read`), here or
    /// on a host.
    static func reason(_ unopenable: Unopenable) -> String {
        switch unopenable {
        case .special: String(localized: "Kelp opens files, not devices or pipes.")
        case .tooBig(let size):
            String(
                localized:
                    "Too big to open here (\(DesignKit.bytes(size, file: true))). Open it with another app."
            )
        case .binary: String(localized: "Kelp Can’t Show This File")
        }
    }

    /// Returns the view the tab shows instead of the file when it couldn't be opened.
    static func message(_ text: String, detail: String? = nil, buttons: [NSButton] = []) -> NSView {
        let container = NSView(), empty = EmptyStateView()
        empty.place(in: container)
        empty.showError(text, text: detail, buttons: buttons)
        return container
    }

    /// Says that a tab opened read only, and why. (A file shown in a page has that page and its status bar to say it.)
    func sayReadOnly() {
        // An SVG is to look at, and whoever opens an archive's file knows what it is.
        guard !SVGPicture.shows(path), ArchiveCopies.origin(path) == nil else { return }
        if GitPicture.version(at: path) != nil {
            return Banner.show(String(localized: "\(title) opens read only: it’s a version from git, not the file."))
        }
        Banner.show(
            RemoteHost.copied(path).map {
                String(localized: "\(title) opens read only: it’s a copy of the file on \($0).")
            }
                ?? String(localized: "\(title) opens read only: it’s too large, or its lines too long, to edit here."))
    }

    /// The status bar's clicks run the editor's commands, and its wrap button names that command's key as it stands.
    func wire(_ bar: EditorStatusBar, to codeEditor: CodeEditor) {
        bar.contextMenu = { [app, weak codeEditor] in EditorStatusBar.menu(app, language: codeEditor?.languageId) }
        bar.onWrap = { [app] in app.extensions.run("editor.toggleWordWrap") }
        bar.wrapTip = app.extensions.hint(String(localized: "Long lines wrap"), "editor.toggleWordWrap")
        bar.onProblems = { [app] in app.extensions.run("files.showProblems") }
    }
}
