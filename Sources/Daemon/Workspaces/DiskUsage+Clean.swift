import AgentData
import Core
import Foundation
import GitKit

/// Cleans what is trash in a project (`repo.diskClean`) when the user asks. By itself it cleans in
/// `DiskUsage+AutoClean`.
extension DiskUsage {
    /// Deletes builds for good, which frees their space at once, and moves scratch folders to the Trash. A path goes
    /// only when it is still trash and not in use now, whatever the caller saw. `tell` hears how far it is.
    func clean(
        _ paths: [String], of repo: Repo, now: Date = Date(), tell: @escaping (DiskCleanEvent) -> Void = { _ in }
    ) throws -> RepoRemoveWorktrees.Result {
        guard host(of: repo) == nil else {
            throw RPCError.invalidParams("A project on another machine isn't cleaned.")
        }
        var out = RepoRemoveWorktrees.Result(removed: [], kept: [:])
        let places = try Places(repo, self), open = try Self.openFiles()
        for path in paths {
            let deleting = Deleting { tell(DiskCleanEvent(id: repo.id, path: path, freed: $0, gone: false)) }
            do {
                guard let what = try find(path, in: places) else {
                    out.kept[path] = "Not part of the project."
                    continue
                }
                if let why = refusal(what, open: open, now: now) {
                    out.kept[path] = why
                    continue
                }
                switch what {
                case .build(let entries, let orphan):
                    try delete(entries, by: deleting)
                    // The folder itself stays while its checkout does, which may link to it (`.build` → /tmp/…).
                    if orphan, FileManager.default.names(in: path).isEmpty { rmdir(path) }
                case .scratch: try Trash.move(URL(fileURLWithPath: path))
                }
                out.removed.append(path)
                tell(DiskCleanEvent(id: repo.id, path: path, freed: deleting.freed, gone: true))
            } catch { out.kept[path] = (error as? GitError)?.message ?? error.rpcMessage }
        }
        return out
    }

    /// Something that may be cleaned.
    enum Trashy {
        case build(entries: [String], orphan: Bool)
        case scratch(ClaudeScratch.Folder)
    }

    /// Where a project's trash can be: its checkouts and what was found for it outside them.
    struct Places {
        var roots: [String], xcode: Set<String>, builds: [OutsideBuild], scratch: [ClaudeScratch.Folder]
        init(_ repo: Repo, _ disk: DiskUsage) throws {
            let root = DiskUsage.real(repo.path)
            roots = [root] + (try Git.linkedWorktrees(repo.path, remotes: disk.workspaces.remotes).map(\.path))
            xcode = Set(DiskUsage.builtFor(roots, in: disk.derived))
            builds = DiskUsage.outsideBuilds(root: root, checkouts: roots, in: disk.temp)
            scratch = DiskUsage.scratch(root: root, checkouts: roots, chats: disk.chats, in: disk.temp)
        }
    }

    /// What `path` is, or nil when it isn't the project's to clean. It throws what git says of a build it tracks.
    func find(_ path: String, in places: Places) throws -> Trashy? {
        if let build = places.builds.first(where: { $0.path == path }) {
            return .build(entries: build.entries, orphan: build.orphan)
        }
        if let scratch = places.scratch.first(where: { $0.path == path }) { return .scratch(scratch) }
        let real = Self.real(path)
        if places.xcode.contains(real) { return .build(entries: [real], orphan: false) }
        guard Self.isBuild(real) else { return nil }
        if let why = try refusal(real, roots: places.roots) { throw RPCError.invalidParams(why) }
        return .build(entries: [real], orphan: false)
    }

    static let inUse = "It is in use."

    /// Why it stays for now, or nil when it can go.
    private func refusal(_ what: Trashy, open: [String], now: Date) -> String? {
        switch what {
        case .build(let entries, _):
            let changed = Self.lastChange(of: entries)
            let rests = changed.map { now.timeIntervalSince($0) >= RepoDiskUsage.Item.restsAfter } ?? true
            return rests && !Self.isOpen(entries, open) ? nil : Self.inUse
        case .scratch(let scratch):
            if Self.isWorking(scratch, now: now) || Self.isOpen([scratch.path], open) { return Self.inUse }
            let changed = Self.lastChange(anywhereIn: scratch.path)
            guard changed.map({ now.timeIntervalSince($0) >= RepoDiskUsage.Item.scratchKept }) ?? false else {
                return "It changed this week."
            }
            return Self.work(in: scratch.path, remotes: workspaces.remotes)
        }
    }

    /// The folder in Kelp's home where what is being deleted waits.
    var aside: URL { workspaces.root.appendingPathComponent("cleaning") }

    /// Deletes `paths` for good. They are moved aside first, all at once, so a build that starts meanwhile finds
    /// nothing rather than half of its files.
    private func delete(_ paths: [String], by deleting: Deleting) throws {
        let folder = try setAside(paths, as: "build")
        try deleting.files.removeItem(at: folder.deletingLastPathComponent())
    }

    /// Moves `paths` into a new folder called `name` in Kelp's home and returns it.
    /// Limit: a build on another disk than Kelp's home can't be moved aside, so it stays and says so.
    func setAside(_ paths: [String], as name: String) throws -> URL {
        let folder = aside.appendingPathComponent(UUID().uuidString).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for path in paths {
            let to = folder.appendingPathComponent((path as NSString).lastPathComponent).path
            guard rename(path, to) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        }
        return folder
    }
}

/// Counts the bytes of the files as they are deleted, and tells how many went at most ten times a second.
private final class Deleting: NSObject, FileManagerDelegate {
    let files = FileManager()
    private let tell: (Int) -> Void
    private(set) var freed = 0
    private var told = ContinuousClock.now

    init(tell: @escaping (Int) -> Void) {
        self.tell = tell
        super.init()
        files.delegate = self
    }

    func fileManager(_: FileManager, shouldRemoveItemAtPath path: String) -> Bool {
        var info = stat()
        if lstat(path, &info) == 0 { freed += Int(info.st_blocks) * 512 }
        if told.duration(to: .now) > .milliseconds(100) {
            told = .now
            tell(freed)
        }
        return true
    }
}
