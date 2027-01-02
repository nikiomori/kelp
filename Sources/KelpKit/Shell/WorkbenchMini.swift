import AppKit
import Core
import WorkbenchKit

/// Files opened from Finder (a double-click, Open With, the Dock icon), each in a small window of its own
/// (`MiniKelpWindow`). One file has one editor: a file already open in a tab shows that tab, and a file already in a
/// Mini window brings that window forward, whoever asks for it.
@MainActor
extension Workbench {
    /// Opens what Finder hands Kelp: a folder becomes a project in the main window, and a file opens in a Mini window.
    @_spi(Window) public func openFromFinder(_ urls: [URL]) {
        for url in urls {
            guard let folder = FileHome.isFolder(url.path) else { continue }
            if folder {
                revealMain()
                addProject(path: url.path)
            } else {
                openMini(EditorArea.realPath(url.path))
            }
        }
    }

    /// Shows the file: the tab that already shows it, the Mini window that already has it, or a new Mini window.
    func openMini(_ path: String) {
        let uri = TabURI.file(path)
        if raiseMini(uri) { return }
        if let id = workspace(showing: uri) {
            open(uri, workspace: id)
            bringToFront()
            return
        }
        guard let content = app.extensions.tabProvider(for: uri)?.make(uri) else { return open(uri) }
        let made = MiniKelpWindow(app: app, content: content, path: path)
        let front = miniWindows.last
        miniWindows.append(made)
        made.open(after: front)
        NSApp.activate()
    }

    /// The workspace one of whose tabs shows the file (loaded or not): the one on screen first, then the latest seen.
    func workspace(showing uri: String) -> String? {
        let ids = ([workspaceId].compactMap { $0 } + recentWorkspaces + app.worktrees.map(\.id))
        return ids.first { id in
            app.worktree(id)?.archived == false
                && layouts[id].fileTab(sameFileAs: uri, real: EditorArea.realPath) != nil
        }
    }

    /// Where the file belongs among the projects in the sidebar (not archived ones, nor No Project's chats), preferring
    /// the group on screen, then the latest seen.
    func home(of path: String) -> FileHome {
        let projects = app.openWorkspaces.filter { !NoProject.holds(app.repo($0.repoId)) }
        return FileHome.of(path, in: projects, preferring: [workspaceId].compactMap { $0 } + recentWorkspaces)
    }

    /// Brings forward the Mini window that shows the file of `uri`, and returns false when none does.
    func raiseMini(_ uri: String) -> Bool {
        guard TabURI.scheme(uri) == "file" else { return false }
        let path = EditorArea.realPath(TabURI.filePath(uri).path)
        guard let mini = miniWindows.first(where: { EditorArea.realPath($0.path) == path }) else { return false }
        mini.showWindow(nil)
        if let line = TabURI.filePath(uri).line { mini.content.goTo(line: line) }
        return true
    }

    /// The Mini window that has the keys. While there is one, no editor area has the keyboard (`editor`): ⌘S saves its
    /// file and ⌘W closes it.
    @_spi(Window) public var keyMini: MiniKelpWindow? { miniWindows.first(where: \.hasKeys) }

    /// The Mini window's button: the file moves into the main window as a tab of its project (added first when Kelp
    /// doesn't have it), with its unsaved edits, cursor and undo, and the Mini window closes.
    func moveToProject(_ mini: MiniKelpWindow) {
        Task {
            var id = home(of: mini.path).workspace
            if id == nil { id = await added(mini.home.folder) }
            guard let id else { return }
            show(workspace: id)
            guard let area = window?.editors.current, area.workspaceId == id else { return }
            if area.adopt(mini.content) { mini.dismiss() }
            bringToFront()
        }
    }

    /// Adds the folder as a project (asking about `git init` outside a repository), and returns its workspace.
    private func added(_ folder: String) async -> String? {
        await app.waitForConnection()
        guard let rid = await repoAdd(folder, app)?.id else { return nil }
        let ws = app.repo(rid).map(app.workspaces(of:)) ?? []
        return (ws.first { $0.id == workspaceId } ?? ws.first)?.id
    }

    /// Shows the main window, when Kelp started for a file from Finder and showed only its Mini window. Anything that
    /// shows a workspace, or the main window, calls this first.
    @_spi(Window) public func revealMain() {
        let reveal = mainWaits
        mainWaits = nil
        reveal?()
    }
}
