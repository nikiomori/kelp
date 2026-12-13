import AppKit
import Core
import DesignKit
import KelpKit

/// The folders agents print: ⌘-click shows one in the project on screen in the Files panel, and opens one elsewhere in
/// the Finder once the user says so.
extension TerminalPaths {
    /// Turns a path an agent printed ("Sources/Builtins/", "~/Downloads") into an existing folder, looked up as
    /// `resolve` looks up a file. It stats, so it may run off the main thread.
    nonisolated static func folder(_ token: String, cwd: String, elsewhere: [String] = []) -> String? {
        guard !token.contains("://") || token.hasPrefix("file://") else { return nil }
        let named = split(token).path, raw = (named as NSString).expandingTildeInPath   // which drops a last "/"
        guard named.contains("/") || named.contains("."), named != "." else { return nil }   // a word, not a path
        for candidate in [raw, raw.hasPrefix("a/") || raw.hasPrefix("b/") ? String(raw.dropFirst(2)) : nil].compactMap({
            $0
        }) {
            if let existing = entry(candidate, in: cwd, kind: S_IFDIR) { return existing }
        }
        let found = raw.hasPrefix("/") ? [] : Set(elsewhere.compactMap { entry(raw, in: $0, kind: S_IFDIR) })
        return found.count == 1 ? found.first : nil
    }

    /// Whether `path` is `root` or under it; false without a root.
    nonisolated static func inside(_ path: String, _ root: String?) -> Bool {
        guard let root = root.map({ ($0 as NSString).standardizingPath }) else { return false }
        let path = (path as NSString).standardizingPath
        return path == root || Paths.relative(path, to: root) != nil
    }

    /// Opens a folder an agent named. One in the project on screen shows in the Files panel, the folders on the way
    /// open and it lit (`Workbench.reveal(_:inPanel:)`); one elsewhere opens in the Finder once the user says so in a
    /// sheet, because Files doesn't show it. ⌥ goes to the Finder at once, as it does for a file. `ask` and `finder`
    /// stand in for the sheet and the Finder in tests.
    static func openFolder(
        _ path: String, flags: NSEvent.ModifierFlags, in app: AppModel,
        ask: (@MainActor (NSAlert) async -> Bool)? = nil, finder: @escaping @MainActor (String) -> Void = openInFinder
    ) {
        if flags.contains(.option) { return finder(path) }
        if inside(path, app.worktree(app.workbench.workspaceId)?.path) {
            return app.workbench.reveal(path, inPanel: "files")
        }
        Task {
            guard await (ask ?? { await runSheet($0) == .alertFirstButtonReturn })(folderQuestion(path)) else { return }
            finder(path)
        }
    }

    /// The question before a folder outside the project opens in the Finder: its name, where it is, and its icon.
    static func folderQuestion(_ path: String) -> NSAlert {
        let alert = NSAlert(
            question: String(localized: "Open “\((path as NSString).lastPathComponent)” in Finder?"),
            detail: String(
                localized:
                    "\((path as NSString).abbreviatingWithTildeInPath) is outside this project, so Files doesn’t show it."
            ),
            action: String(localized: "Open in Finder"))
        alert.icon = NSWorkspace.shared.icon(forFile: path)
        return alert
    }

    /// Opens a Finder window on the folder. An app or another bundle is only shown selected, never run.
    static func openInFinder(_ path: String) {
        if NSWorkspace.shared.isFilePackage(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
        }
    }
}
