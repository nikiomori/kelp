import Core
import Foundation
import os

extension Git {
    /// The linked worktree `dir` is in (its top folder, which holds a `.git` file), when that worktree belongs to the
    /// same repository as `folder` and isn't `folder`'s own checkout: an agent's branch of its own (Claude Code's
    /// `.claude/worktrees/…`). Read off the files alone, no git run, because each of an agent's hooks asks it.
    public static func linkedWorktree(containing dir: String, besides folder: String) -> String? {
        guard let here = checkout(dir), here.linked, let home = checkout(folder), here.top != home.top,
            let repository = commonDir(here.top)?.resolvingSymlinksInPath(),
            repository == commonDir(home.top)?.resolvingSymlinksInPath()
        else { return nil }
        return here.top
    }

    /// The branch a checkout has out, read from its HEAD file; nil while HEAD is detached or can't be read.
    public static func headBranch(_ folder: String) -> String? {
        guard let checkout = checkout(folder), let gitDir = gitDir(checkout.top),
            let data = FileManager.default.contents(atPath: gitDir.path + "/HEAD"),
            let head = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            head.hasPrefix("ref: refs/heads/")
        else { return nil }
        return String(head.dropFirst("ref: refs/heads/".count))
    }

    /// When `branch` was made in the repository `folder` is in, from the first entry of its log; nil without one. Read
    /// off the file, no git run.
    public static func branchMade(_ branch: String, in folder: String) -> Date? {
        guard let top = checkout(folder)?.top, let common = commonDir(top),
            let log = String(contentsIfAny: common.appendingPathComponent("logs/refs/heads/" + branch)),
            // "<old> <new> <name> <email> <seconds> <zone>\t<what happened>"
            let who = log.prefix(while: { !$0.isNewline }).split(separator: "\t").first,
            let seconds = who.split(separator: " ").dropLast().last.flatMap({ TimeInterval($0) })
        else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    /// The repositories directly inside `folder`, by folder name and in name order, when `folder` itself isn't in one:
    /// a project made of several repositories side by side (`RepoKey`). A folder that links to a repository counts.
    /// Hidden folders don't. A branch's folder of them (`addWorktrees`) holds a worktree of each and links to the rest
    /// of the project, so there a link counts not: a linked folder that became a repository since is the project's own
    /// checkout, not one on the branch. Read off the files alone, no git run, because each read of the folder's git
    /// asks it. Limit: a remote project's folder here holds only its marker, so it holds no repositories.
    public static func nestedRepos(_ folder: String) -> [String] {
        guard checkout(folder) == nil,
            let top = FileManager.default.enumerator(
                at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil,
                options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles])
        else { return [] }
        let repos = top.compactMap { ($0 as? URL)?.lastPathComponent }.filter { name in
            FileManager.default.fileExists(atPath: folder + "/" + name + "/.git")
        }
        let branchFolder = repos.contains { isLinkedWorktree(folder + "/" + $0) }
        return (branchFolder ? repos.filter { !isLink(folder + "/" + $0) } : repos).sorted()
    }

    /// Whether `path` is a linked worktree: its `.git` is a file, as `git worktree add` writes it.
    static func isLinkedWorktree(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path + "/.git", isDirectory: &dir) && !dir.boolValue
    }

    /// Where git keeps the state of the checkout at `top` when its `.git` is a file (a linked worktree, a submodule):
    /// the folder all of the repository's worktrees share, and which of its file events are about this checkout, named
    /// as if its `.git` were a folder. nil for any other checkout, and when that folder is gone.
    /// Of the branches only the one checked out here counts, with its namesake on a remote. Otherwise each commit would
    /// have git read again in every worktree.
    /// Limit: a branch that follows one of another name (origin/main) isn't told when that one moves.
    public static func gitElsewhere(_ top: String) -> (
        folder: String, about: @Sendable ([FileWatcher.Change]) -> [FileWatcher.Change]
    )? {
        guard isLinkedWorktree(top), let own = gitDir(top).flatMap({ Paths.real($0.path) }),
            let shared = commonDir(top).flatMap({ Paths.real($0.path) })
        else { return nil }
        @Sendable func about(_ changes: [FileWatcher.Change]) -> [FileWatcher.Change] {
            lazy var branch = headBranch(top)   // read only once some branch moved
            return changes.compactMap { change in
                // An event that names no item (history dropped, a folder to scan again) could be about anything.
                if change.flags & FileWatcher.Change.itemFlags == 0 { return .init(path: top, flags: change.flags) }
                let mine = Paths.relative(change.path, to: own)
                guard let file = mine ?? Paths.relative(change.path, to: shared) else { return nil }
                let counts =
                    mine != nil || file == "packed-refs" || file == "info/exclude"
                    || file.hasPrefix("refs/") && branch.map { file.hasSuffix("/" + $0) } == true
                return counts ? .init(path: top + "/.git/" + file, flags: change.flags) : nil
            }
        }
        return (shared, about)
    }

    /// A main checkout's default branch read off its files, as `defaultBranch` asks git: origin's HEAD, else main or
    /// master where one is there, else the branch checked out. No git runs, because a folder of repositories
    /// (`RepoKey`) names each one's base wherever its project's is read.
    public static func defaultBranchFromFiles(_ repo: String) -> String {
        let git = repo + "/.git/"
        func text(_ file: String) -> String {
            FileManager.default.contents(atPath: git + file).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        let packed = text("packed-refs"), origin = text("refs/remotes/origin/HEAD")
        if origin.hasPrefix("ref: refs/remotes/origin/") {
            return origin.dropFirst("ref: refs/remotes/origin/".count).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let local = ["main", "master"].first {
            FileManager.default.fileExists(atPath: git + "refs/heads/" + $0) || packed.contains(" refs/heads/\($0)\n")
        }
        return local ?? headBranch(repo) ?? "main"
    }

    /// The top folder of the checkout `path` is in, and whether it is a linked worktree (its `.git` is a file).
    private static func checkout(_ path: String) -> (top: String, linked: Bool)? {
        var url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        while url.path != "/" {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path, isDirectory: &isFolder) {
                // Resolved here, where the folder is there: a path under it that isn't (a hook's cwd) resolves no link.
                return (url.resolvingSymlinksInPath().path, !isFolder.boolValue)
            }
            url.deleteLastPathComponent()
        }
        return nil
    }

    /// The git folder of the checkout whose top folder is `top`: its `.git` folder, or the one its `.git` file points
    /// at (a linked worktree's, a submodule's). nil when there is no `.git` or its file names no folder.
    static func gitDir(_ top: String) -> URL? {
        let dotGit = URL(fileURLWithPath: top).appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit.path, isDirectory: &isDir) else { return nil }
        if isDir.boolValue { return dotGit }
        guard let text = String(contentsIfAny: dotGit), text.hasPrefix("gitdir: ") else { return nil }
        let pointed = text.dropFirst(8).trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(fileURLWithPath: pointed, relativeTo: URL(fileURLWithPath: top, isDirectory: true))
            .standardizedFileURL
    }

    /// The git folder that all of a repository's worktrees share, where its config, refs and `info/exclude` live, for
    /// the checkout whose top folder is `top`: its git folder, or the one that folder's `commondir` file names.
    public static func commonDir(_ top: String) -> URL? {
        guard let gitDir = gitDir(top) else { return nil }
        guard let common = String(contentsIfAny: gitDir.appendingPathComponent("commondir")) else { return gitDir }
        return URL(fileURLWithPath: common.trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: gitDir)
            .standardizedFileURL
    }

    /// A number that stays the same while `branches` would read the same in the checkout whose top folder is `top`,
    /// made of the stats of the files git keeps that in, no git run: HEAD, every ref with the folders they are in, the
    /// config (upstreams, remotes), where a shallow history ends, and the packs, by which git picks how long a short
    /// hash is. Kelp's own refs, a new one with each turn, are no branches and aren't in it. nil when `top` holds no
    /// repository here (a remote project's folder).
    /// Limit: the user's own git config, a file the repository's config includes and a new object whose hash begins as
    /// HEAD's does aren't in it; what they change here shows once a ref or the repository's config changes too. Nor are
    /// refs kept in a folder elsewhere (`extensions.refStorage` naming one, new in git 2.54).
    static func refsStamp(_ top: String) -> Int? {
        guard let own = gitDir(top)?.path, let shared = commonDir(top)?.path else { return nil }
        var stamp = Hasher()
        @discardableResult func add(_ path: String) -> Bool {
            var info = stat()
            let found = stat(path, &info) == 0
            // Any write moves the change time, and git writes a file by renaming a new one, another inode, over it.
            stamp.combine(info.st_ino)
            stamp.combine(info.st_size)
            stamp.combine(info.st_ctimespec.tv_sec)
            stamp.combine(info.st_ctimespec.tv_nsec)
            return found
        }
        let refs = URL(fileURLWithPath: shared + "/refs").resolvingSymlinksInPath()   // `git-new-workdir` links it
        guard add(own + "/HEAD"), add(refs.path) else { return nil }
        for file in ["config.worktree", "reftable/tables.list"] { add(own + "/" + file) }
        for file in ["packed-refs", "config", "shallow", "objects/pack", "reftable/tables.list"] {
            add(shared + "/" + file)
        }
        let all = FileManager.default.enumerator(at: refs, includingPropertiesForKeys: nil)
        while let ref = all?.nextObject() as? URL {
            if all?.level == 1, ref.lastPathComponent == "kelp" { all?.skipDescendants() } else { add(ref.path) }
        }
        return stamp.finalize()
    }

    /// The host of the repository's `origin` (github.com) for the repository `cwd` is in: where `git push` and `gh`
    /// go. Read off its config file, no git runs.
    public static func originHost(_ cwd: String) -> String? {
        guard let file = RepoFilters.configFile(cwd), let config = String(contentsIfAny: URL(fileURLWithPath: file))
        else {
            return nil
        }
        var inOrigin = false
        for line in config.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") { inOrigin = line == "[remote \"origin\"]" }
            if inOrigin, line.hasPrefix("url"), let eq = line.firstIndex(of: "=") {
                return host(ofRemote: line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    /// The host in a remote's URL: `git@github.com:o/r.git`, `https://github.com/o/r`, `ssh://git@host:22/r`.
    static func host(ofRemote url: String) -> String? {
        if let parsed = URL(string: url), let host = parsed.host, !host.isEmpty { return host }
        guard let colon = url.firstIndex(of: ":"), !url.hasPrefix("/") else { return nil }
        return url[..<colon].split(separator: "@").last.map(String.init)
    }
}

/// The branches a git watch last read in a folder. An agent writing files changes none of the refs, so they are read
/// again only once the refs moved (`Git.refsStamp`), and always for a remote project.
public final class LastBranches: Sendable {
    private let last = OSAllocatedUnfairLock<(stamp: Int, branches: BranchInfo)?>(initialState: nil)
    public init() {}

    /// Returns what `Git.branches` would. The stamp comes before the read, so a ref that moves during it is read again
    /// next time.
    public func read(_ path: String, remotes: Remotes) throws -> BranchInfo {
        let stamp = Git.refsStamp(path)
        if let stamp, var known = last.withLock({ $0?.stamp == stamp ? $0?.branches : nil }) {
            // Looked at each time: a merge begun and aborted since leaves every stat as it was.
            known.merging = Git.isMerging(path, remotes: remotes)
            return known
        }
        let branches = try Git.branches(path, remotes: remotes)
        // Git failing to name a detached HEAD or to count what is to push leaves a nil, which isn't kept.
        let unread =
            branches.current == nil
            ? branches.head == nil
            : branches.head != nil && branches.ahead == nil && !branches.remote.isEmpty
        last.withLock { $0 = unread ? nil : stamp.map { ($0, branches) } }
        return branches
    }
}
