// What a row says beyond its name and letter: the size of a big file or folder, and the card on hover.
import AppKit
import Core
import DesignKit
import KelpKit

/// The sizes the tree shows and the file card, kept for the panel.
@MainActor
final class FileRowExtras {
    /// A folder shows its size from 100 MB, as the disk measure found it.
    static let bigFolder = 100_000_000
    let card: FileCard
    /// The big files of the listing on show (`files.big`), by path.
    private(set) var bigFiles: [String: Int] = [:]
    private var reading: Task<Void, Never>?

    init(app: AppModel) { card = FileCard(app: app) }

    /// Reads which files are big, once per listing, and calls `changed` when that differs from what the rows show.
    func readBig(_ id: String, app: AppModel, changed: @escaping @MainActor () -> Void) {
        reading?.cancel()
        reading = Task {
            let found = await app.quiet(FilesBig(id: id)) ?? [:]
            guard !Task.isCancelled, found != bigFiles else { return }
            bigFiles = found
            changed()
        }
    }

    /// The size a row shows ("3.7 MB"), or nil: a file of 1 MB or more, a folder of 100 MB or more that the disk
    /// measure sized (`items`, with paths under `root`). The measure's paths have their links resolved (/tmp is
    /// /private/tmp), so `root` is resolved the same way.
    static func size(
        of path: String, folder: Bool, files: [String: Int], items: [RepoDiskUsage.Item]?, root: String
    ) -> String? {
        guard folder else { return files[path].flatMap { $0 >= FilesBig.bigFile ? DiskNames.size($0) : nil } }
        let full = (Paths.real(root) ?? root) + "/" + path
        let bytes = items?.first { $0.what != .files && $0.path == full }.map(\.bytes).flatMap {
            $0 >= bigFolder ? $0 : nil
        }
        return bytes.map { DiskNames.size($0) }
    }
}

extension FilesPanel {
    /// Follows what the sizes come from: each listing reads the big files again, and a new disk measure redraws the
    /// folders.
    /// Limit: a file that grows past 1 MB shows its size at the next listing (a file made, moved or removed).
    func followSizes() {
        let app = app, disk = disk
        track(owner: self) {
            app.latest(FilesEvent.self, app.workbench.workspaceId ?? "")?.paths
        } changed: { [weak self] _ in
            // The sizes on show stay until the new ones are in, so rows don't blink at each listing.
            guard let self, let id = app.workbench.workspaceId else { return }
            extras.readBig(id, app: app) { [weak self] in self?.reloadIcons() }
        }
        track(owner: self) {
            app.worktree(app.workbench.workspaceId).flatMap { disk.byRepo[$0.repoId]?.at }
        } changed: { [weak self] _ in
            self?.reloadIcons()
        }
    }

    /// Draws every row again, once the panel shows if it is hidden.
    func reloadIcons() {
        whenShown.run { [outline] in
            outline.reloadData(forRowIndexes: IndexSet(0..<outline.numberOfRows), columnIndexes: [0])
        }
    }

    /// The size on `node`'s row, if it shows one.
    func size(_ node: FileNode) -> String? {
        let items = worktree.flatMap { disk.byRepo[$0.repoId]?.items }
        return FileRowExtras.size(
            of: node.path, folder: node.children != nil, files: extras.bigFiles, items: items, root: root)
    }

    /// Called when the pointer comes onto a row or leaves it. A file's card shows after a moment; a folder has none.
    func hover(_ node: FileNode?, over cell: NSView) {
        guard let node, node.children == nil, let worktree else {
            return extras.card.hover(nil, rect: .zero, in: outline)
        }
        let row = outline.row(for: cell)
        let target = FileCard.Target(
            worktree: worktree, path: node.path, change: status[node.path],
            also: app.sharedFiles(app.gitKey(worktree.id))[node.path] ?? [])
        extras.card.hover(target, rect: row >= 0 ? outline.rect(ofRow: row) : cell.frame, in: outline)
    }
}
