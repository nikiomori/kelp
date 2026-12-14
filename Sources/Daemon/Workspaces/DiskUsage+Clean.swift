import AgentData
import Core
import Foundation
import GitKit

/// Cleans what is trash in a project (`repo.diskClean`), when the user asks and, once told to, daily by itself.
extension DiskUsage {
    /// Deletes builds for good, which frees their space at once, and moves scratch folders to the Trash. A path goes
    /// only when it is still trash and not in use now, whatever the caller saw.
    func clean(_ paths: [String], of repo: Repo, now: Date = Date()) throws -> RepoRemoveWorktrees.Result {
        guard host(of: repo) == nil else {
            throw RPCError.invalidParams("A project on another machine isn't cleaned.")
        }
        var out = RepoRemoveWorktrees.Result(removed: [], kept: [:])
        let places = try Places(repo, self), open = try Self.openFiles()
        for path in paths {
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
                    try delete(entries)
                    // The folder itself stays while its checkout does, which may link to it (`.build` → /tmp/…).
                    if orphan, FileManager.default.names(in: path).isEmpty { rmdir(path) }
                case .scratch: try Trash.move(URL(fileURLWithPath: path))
                }
                out.removed.append(path)
            } catch { out.kept[path] = (error as? GitError)?.message ?? error.rpcMessage }
        }
        return out
    }

    /// Cleans in every project on this Mac what has been unused for `days` days. Returns the paths that went.
    @discardableResult func cleanUnused(after days: Double, now: Date = Date()) throws -> [String] {
        guard days > 0 else { return [] }
        var gone: [String] = []
        for repo in try workspaces.store.repos() where host(of: repo) == nil && Self.exists(repo.path) {
            Log.store.attempt("cleaning \(repo.name)") {
                let items = try measure(repo).filter { $0.cleansByItself(after: days, now: now) }
                guard !items.isEmpty else { return }
                let done = try clean(items.map(\.path), of: repo, now: now)
                let freed = items.filter { done.removed.contains($0.path) }.reduce(0) { $0 + $1.bytes }
                Log.store.notice("cleaned \(done.removed.count) of \(items.count) unused, \(freed >> 20) MB")
                gone += done.removed
            }
        }
        return gone
    }

    /// What the daemon does once a day: it deletes what an earlier clean was stopped in the middle of deleting, then
    /// cleans what has been unused for `days` days.
    func cleanDaily(after days: Double) {
        if Self.exists(aside.path) {
            Log.store.attempt("finishing a clean") { try FileManager.default.removeItem(at: aside) }
        }
        Log.store.attempt("cleaning unused builds") { try cleanUnused(after: days) }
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

    /// Why it stays for now, or nil when it can go.
    private func refusal(_ what: Trashy, open: [String], now: Date) -> String? {
        switch what {
        case .build(let entries, _):
            let changed = Self.lastChange(of: entries)
            let rests = changed.map { now.timeIntervalSince($0) >= RepoDiskUsage.Item.restsAfter } ?? true
            return rests && !Self.isOpen(entries, open) ? nil : "It is in use."
        case .scratch(let scratch):
            if Self.isWorking(scratch, now: now) || Self.isOpen([scratch.path], open) { return "It is in use." }
            let changed = Self.lastChange(anywhereIn: scratch.path)
            guard changed.map({ now.timeIntervalSince($0) >= RepoDiskUsage.Item.scratchKept }) ?? false else {
                return "It changed this week."
            }
            return Self.work(in: scratch.path, remotes: workspaces.remotes)
        }
    }

    /// The folder in Kelp's home where what is being deleted waits.
    private var aside: URL { workspaces.root.appendingPathComponent("cleaning") }

    /// Deletes `paths` for good. They are moved aside first, all at once, so a build that starts meanwhile finds
    /// nothing rather than half of its files.
    private func delete(_ paths: [String]) throws {
        let folder = try setAside(paths, as: "build")
        try FileManager.default.removeItem(at: folder.deletingLastPathComponent())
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
