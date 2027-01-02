import AppKit
import Core
@_spi(Window) import KelpKit

/// What Finder hands Kelp, and the main window that waits while Kelp, started for a file, shows only its Mini window.
extension AppDelegate {
    /// Opens what Finder hands Kelp (a double-click, Open With, the Dock icon, `open -a Kelp <path>`): a folder becomes
    /// a project, and a file opens in a Mini window (`Workbench.openFromFinder`). A web page comes from another app
    /// when Kelp is the Mac's browser. Whatever opens Kelp this way waits until the projects are known.
    func application(_ sender: NSApplication, open urls: [URL]) {
        if pendingOpens != nil {
            pendingOpens? += urls
            return
        }
        for u in urls where u.scheme == "kelp" {
            app.workbench.revealMain()
            KelpLinks(app).handle(u)
        }
        for u in urls where ["http", "https"].contains(u.scheme?.lowercased()) {
            app.workbench.open(fromApp: u.absoluteString)
        }
        app.workbench.openFromFinder(urls.filter(\.isFileURL))
    }

    /// Puts back what the main window showed: the last workspace, the groups in windows of their own, and unsaved
    /// files. A workspace shown meanwhile (from a Mini window's button) stays on screen.
    func restoreWorkspaces() async {
        await app.waitForConnection()
        #if DEBUG
            let pick = ProcessInfo.processInfo.environment["KELP_SNAPSHOT_WORKTREE"].flatMap { name in
                app.worktrees.first { $0.id == name || $0.branch == name || $0.note == name }
            }
        #else
            let pick: Worktree? = nil
        #endif
        let last = app.uiState["workbench.lastWorkspace"]?.string.flatMap { app.worktree($0) }
        // Wait for the next turn of the run loop, so the sidebar lays out its new rows before it gets a selection.
        try? await Task.sleep(for: .milliseconds(30))
        // With nothing to go back to, the first run shows Welcome, not the No Project screen.
        let first = app.worktrees.first { !$0.archived && !NoProject.holds(app.repo($0.repoId)) }
        if app.workbench.workspaceId == nil, let workspace = pick ?? last ?? first {
            app.workbench.show(workspace: workspace.id)
        }
        app.workbench.restoreHalves()
        app.workbench.reopenOwnWindows()
        await UnsavedBackups.reopen(app, in: app.workbench.editors)
        WorkspaceActions(app).closeIdle()   // after the unsaved tabs are back in their groups
    }

    /// Shows the main window that waited while Kelp showed only a Mini window, at once (a Mini window closing next
    /// mustn't leave Kelp with no window, which quits it), then puts back what it showed.
    func revealMain() {
        showWhenSettingsArrive()
        showMain()
        Task { await restoreWorkspaces() }
    }

    /// A Dock click shows the main window that waited behind a Mini window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        app.workbench.revealMain()
        return true
    }

    static func isFile(_ url: URL) -> Bool { url.isFileURL && FileHome.isFolder(url.path) == false }
}
