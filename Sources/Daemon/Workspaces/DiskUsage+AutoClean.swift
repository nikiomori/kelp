import Core
import Foundation

/// Cleans by itself, once a day, what has been unused for as long as the user said, and keeps what that did in each
/// project (`repo.autoClean`).
extension DiskUsage {
    private static let autoCleansKey = "disk.autoCleans"

    /// What cleaning by itself last did, by project.
    func autoCleans() throws -> [String: AutoClean] {
        try workspaces.store.daemonState(Self.autoCleansKey, as: [String: AutoClean].self) ?? [:]
    }

    /// What the daemon does once a day: it deletes what an earlier clean was stopped in the middle of deleting, then
    /// cleans the builds unused for `builds` days and the scratch folders untouched for `scratch` days.
    func cleanDaily(builds: Double, scratch: Double) {
        if Self.exists(aside.path) {
            Log.store.attempt("finishing a clean") { try FileManager.default.removeItem(at: aside) }
        }
        Log.store.attempt("cleaning unused builds") { try cleanUnused(builds: builds, scratch: scratch) }
    }

    /// Cleans in every project on this Mac that the user didn't leave out. 0 days is never. Returns the paths that
    /// went.
    @discardableResult func cleanUnused(builds: Double, scratch: Double, now: Date = Date()) throws -> [String] {
        guard builds > 0 || scratch > 0 else { return [] }
        let leftOut = try workspaces.store.daemonState(Repo.notCleanedKey, as: [String].self) ?? []
        let repos = try workspaces.store.repos().filter {
            !leftOut.contains($0.id) && host(of: $0) == nil && Self.exists($0.path)
        }
        // A measure takes everything for in use when the open files can't be listed, so that is asked first: else
        // nothing would be cleaned and nobody told.
        let listed = Result { try Self.openFiles() }
        var gone: [String] = []
        for repo in repos {
            do {
                _ = try listed.get()
                gone += try cleanUnused(in: repo, builds: builds, scratch: scratch, now: now)
            } catch {
                Log.store.error("cleaning \(repo.name): \(error.rpcMessage)")
                note(repo) { $0.failed = .init(at: now, why: error.rpcMessage) }
            }
        }
        return gone
    }

    private func cleanUnused(in repo: Repo, builds: Double, scratch: Double, now: Date) throws -> [String] {
        let trash = try measure(repo).filter { item in
            var rested = item
            rested.inUse = false
            return rested.cleansByItself(after: item.what == .scratch ? scratch : builds, now: now)
        }
        let items = trash.filter { $0.inUse != true }
        let done = items.isEmpty ? .init(removed: [], kept: [:]) : try clean(items.map(\.path), of: repo, now: now)
        let went = items.filter { done.removed.contains($0.path) }, freed = went.reduce(0) { $0 + $1.bytes }
        let stayed = items.filter { done.kept[$0.path].map { $0 != Self.inUse } ?? false }
        let busy = trash.count { $0.what == .build && ($0.inUse == true || done.kept[$0.path] == Self.inUse) }
        if !items.isEmpty { Log.store.notice("cleaned \(went.count) of \(items.count) unused, \(freed >> 20) MB") }
        note(repo) {
            $0.failed = nil
            if !went.isEmpty {
                let some = went.count { $0.what == .build }
                $0.cleaned = .init(
                    at: now, bytes: freed, builds: some, scratch: went.count - some, inUse: busy, kept: stayed.count,
                    why: stayed.first.flatMap { done.kept[$0.path] })
            } else if let build = stayed.first(where: { $0.what == .build }), let why = done.kept[build.path] {
                $0.failed = .init(at: now, why: why)   // a scratch folder that stays holds work, which is no failure
            }
        }
        return done.removed
    }

    /// Changes what is kept for `repo` and tells the windows, when it is something else than before. Projects that are
    /// gone are dropped.
    private func note(_ repo: Repo, _ change: (inout AutoClean) -> Void) {
        Log.store.attempt("keeping what a clean did") {
            var all = try autoCleans()
            var clean = all[repo.id] ?? AutoClean()
            change(&clean)
            guard clean != all[repo.id] ?? AutoClean() else { return }
            let there = Set(try workspaces.store.repos().map(\.id))
            all[repo.id] = clean
            try workspaces.store.setDaemonState(Self.autoCleansKey, all.filter { there.contains($0.key) })
            workspaces.notify(AutoCleanEvent(id: repo.id, clean: clean))
        }
    }
}
