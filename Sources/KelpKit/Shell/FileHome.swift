import Core
import Foundation

/// Where a file belongs: a project Kelp has, or else the folder Kelp would add as one (the git repository the file
/// sits in, or the file's own folder). A file opened from Finder gets its Mini window's button and subtitle from it.
package struct FileHome: Equatable {
    /// The workspace that holds the file, or nil when no project of Kelp's does.
    let workspace: String?
    /// The folder the button shows or adds: the project's, the repository's, or the file's own.
    let folder: String
    /// The folder's name and the folders under it down to the file ("kelp-site › src"), for the window's subtitle.
    let trail: String

    /// `worktrees` are the projects a file may belong to (not archived ones). Of several workspaces on the same folder
    /// (a project's groups), the first in `preferring` wins.
    static func of(_ path: String, in worktrees: [Worktree], preferring: [String] = []) -> FileHome {
        if let found = project(of: path, in: worktrees, preferring: preferring) {
            return FileHome(workspace: found.worktree.id, folder: found.worktree.path, path: path)
        }
        let own = (path as NSString).deletingLastPathComponent
        return FileHome(workspace: nil, folder: repository(holding: own) ?? own, path: path)
    }

    private init(workspace: String?, folder: String, path: String) {
        self.workspace = workspace
        self.folder = folder
        let inside = Paths.relative((path as NSString).deletingLastPathComponent, to: folder)
        trail = ([(folder as NSString).lastPathComponent] + (inside?.split(separator: "/").map(String.init) ?? []))
            .joined(separator: " › ")
    }

    /// Whether `path` is a folder (true), a file (false), or nothing there (nil): what Finder or a drop hands Kelp.
    @_spi(Window) public static func isFolder(_ path: String) -> Bool? {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) ? folder.boolValue : nil
    }

    /// The nearest folder at or above `folder` that holds a `.git` (a folder, or a file in a git worktree).
    static func repository(holding folder: String) -> String? {
        var at = folder
        while at != "/", !at.isEmpty {
            if FileManager.default.fileExists(atPath: at + "/.git") { return at }
            at = (at as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Returns the innermost workspace holding `path`, and the path inside it. Real paths count too, so a file opened
    /// through a symlink (/tmp is /private/tmp) still belongs to its project. Only the file's folder is resolved, not
    /// the file itself, so a link to a file elsewhere stays in the project where it was opened. Of workspaces on the
    /// same folder, the first in `preferring` wins, or else the first listed.
    package static func project(
        of path: String, in worktrees: [Worktree], preferring: [String] = []
    ) -> (worktree: Worktree, file: String)? {
        let url = URL(fileURLWithPath: path), folder = url.deletingLastPathComponent().path
        let real = (Paths.real(folder) ?? folder) + "/" + url.lastPathComponent
        let found = worktrees.compactMap { worktree -> (Worktree, String)? in
            for (candidate, base) in [(path, worktree.path), (real, Paths.real(worktree.path) ?? worktree.path)] {
                if let inside = Paths.relative(candidate, to: base) { return (worktree, inside) }
            }
            return nil
        }
        guard let longest = found.map(\.0.path.count).max() else { return nil }
        let innermost = found.filter { $0.0.path.count == longest }
        let rank = { (id: String) in preferring.firstIndex(of: id) ?? preferring.count }
        let pick = innermost.enumerated().min { (rank($0.1.0.id), $0.0) < (rank($1.1.0.id), $1.0) }?.1
        return pick.map { (worktree: $0.0, file: $0.1) }
    }
}
