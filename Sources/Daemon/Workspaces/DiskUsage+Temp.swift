import AgentData
import Core
import Foundation
import GitKit

/// Finds what was left in `/tmp` for a project: builds made there (`swift build --scratch-path`) and its chats' scratch
/// folders. Only what itself says whose it is counts, because anything else in `/tmp` may be someone else's.
extension DiskUsage {
    /// A build folder outside the project.
    struct OutsideBuild {
        /// The folder, and what in it the build made. The rest is someone else's, such as other builds' folders kept
        /// inside this one, and stays.
        var path: String, entries: [String]
        /// The checkout it was made for, and whether that still exists.
        var checkout: String, orphan: Bool
    }

    /// The builds for `root` or one of `checkouts` in `temp` and in its folders. A checkout that is gone counts when it
    /// was in the project's folder, where agents' worktrees are.
    /// Limit: only Swift packages' builds are found, because only they write down the package's folder.
    static func outsideBuilds(root: String, checkouts: [String], in temp: String) -> [OutsideBuild] {
        let top = folders(in: temp)
        return (top + top.flatMap(folders)).compactMap { path in
            guard let checkout = checkout(ofBuild: path),
                (checkouts + [root]).contains(where: { Paths.inside(checkout, $0) }),
                // A build in the project's folder is listed as its own (`isBuild`).
                !checkouts.contains(where: { Paths.inside(path, $0) })
            else { return nil }
            let entries = FileManager.default.names(in: path).filter(isSwiftBuild).map { path + "/" + $0 }
            return OutsideBuild(path: path, entries: entries, checkout: checkout, orphan: !exists(checkout))
        }
    }

    /// The package that a Swift build folder was made for, as the build wrote it down. Nil when the folder isn't one.
    static func checkout(ofBuild path: String) -> String? {
        // The manifest of Swift's newer build system starts with its workspace, named by the package's folder.
        if let file = FileHandle(forReadingAtPath: path + "/manifest.pif") {
            defer { file.closeQuietly() }
            let head =
                Log.store.attempt("reading \(path)") { try file.read(upToCount: 4096) ?? Data() }
                .map { String(decoding: $0, as: UTF8.self) } ?? ""
            if let start = head.range(of: "\"Workspace:/"), let end = head[start.upperBound...].firstIndex(of: "\"") {
                return "/" + head[start.upperBound..<end]
            }
        }
        // The older one names the package only beside a binary that the package itself holds.
        guard let data = FileManager.default.contents(atPath: path + "/workspace-state.json"),
            let state = Log.store.attempt("reading \(path)", { try JSONDecoder().decode(SwiftState.self, from: data) })
        else { return nil }
        return state.object.artifacts?.first { $0.packageRef.kind == "root" }?.packageRef.location
    }

    private struct SwiftState: Decodable {
        struct Object: Decodable { var artifacts: [Artifact]? }
        struct Artifact: Decodable { var packageRef: Package }
        struct Package: Decodable { var kind: String, location: String }
        var object: Object
    }

    /// Returns whether `name` is something `swift build` makes in its folder.
    static func isSwiftBuild(_ name: String) -> Bool {
        [
            "artifacts", "build.db", "CACHEDIR.TAG", "checkouts", "debug", "index-build", "manifest.pif", "out",
            "plugins", "prebuilts", "registry", "release", "repositories", "workspace-state.json", ".lock"
        ].contains(name) || name.hasPrefix(".buildSystem_") || name.contains("-apple-macosx")
            || ["debug.yaml", "release.yaml", "plugin-tools.yaml"].contains(name)
    }

    /// The folders in `path` that are the user's, without links.
    private static func folders(in path: String) -> [String] {
        FileManager.default.names(in: path).map { path + "/" + $0 }.filter {
            var info = stat()
            return lstat($0, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid()
        }
    }

    /// The scratch folders of the project's chats: those in its folder and its checkouts, and in agents' worktrees that
    /// are gone by now.
    static func scratch(root: String, checkouts: [String], chats: URL, in temp: String) -> [ClaudeScratch.Folder] {
        let own = Set(checkouts.map(claudeName)), gone = claudeName(root + "/.claude/worktrees/")
        let projects = FileManager.default.items(in: chats).filter {
            own.contains($0.lastPathComponent) || $0.lastPathComponent.hasPrefix(gone)
        }
        return ClaudeScratch.folders(of: projects, in: temp)
    }

    /// Whether the scratch folder's chat works now: it said something within the hour, in Kelp or in any terminal.
    static func isWorking(_ scratch: ClaudeScratch.Folder, now: Date = Date()) -> Bool {
        now.timeIntervalSince(scratch.spoke) < RepoDiskUsage.Item.restsAfter
    }

    /// When one of `paths`, or something directly in one, last changed. A build writes there each time it runs.
    static func lastChange(of paths: [String]) -> Date? {
        (paths + paths.flatMap { path in FileManager.default.names(in: path).map { path + "/" + $0 } }).compactMap(
            modified
        ).max()
    }

    /// When someone last worked in the checkout: committed, switched or staged, or changed a file that isn't committed.
    /// Nil when it is gone or isn't a repository.
    static func lastWork(in checkout: String, remotes: Remotes) -> Date? {
        guard exists(checkout + "/.git") else { return nil }
        return Log.store.attempt("asking when \(checkout) was worked in") {
            let git = try Git.run(["rev-parse", "--absolute-git-dir"], cwd: checkout, remotes: remotes)
                .trimmingCharacters(in: .newlines)
            let files = try Git.run(
                ["ls-files", "-z", "-m", "-o", "--exclude-standard"], cwd: checkout, remotes: remotes)
            let own = ["index", "HEAD", "logs/HEAD"].map { git + "/" + $0 }
            let changed = files.split(separator: "\0").map { checkout + "/" + $0 }
            return (own + changed).compactMap(modified).max()
        } ?? nil
    }

    /// When anything in `folder`, at any depth, last changed.
    static func lastChange(anywhereIn folder: String) -> Date? {
        let inside = FileManager.default.enumerator(atPath: folder)
        var last = modified(folder)
        while let name = inside?.nextObject() as? String {
            if let at = modified(folder + "/" + name), at > last ?? .distantPast { last = at }
        }
        return last
    }

    private static func modified(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
    }

    /// Every file and folder the user's programs have open, running programs and working folders included. It throws
    /// when they can't be listed, because then nothing can be said to be unused.
    static func openFiles() throws -> [String] {
        // lsof ends with 1 when it couldn't look at some process, and still lists the rest.
        let out = try Subprocess.output(
            ["/usr/sbin/lsof", "-nPw", "-u", String(getuid()), "-Fn"], cwd: "/", ok: [0, 1])
        let open = String(decoding: out, as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("n/") }
        guard !open.isEmpty else { throw RPCError.internalError("The open files weren't listed.") }
        return Set(open).map { String($0.dropFirst()) }
    }

    /// Returns whether one of the `open` files is one of `paths` or in one.
    static func isOpen(_ paths: [String], _ open: [String]) -> Bool {
        paths.contains { path in open.contains { $0 == path || $0.hasPrefix(path + "/") } }
    }

    /// Why a scratch folder must stay: it holds a git worktree, which belongs to its repository, or a repository with
    /// changes nobody committed. Returns nil when it can go.
    static func work(in scratch: String, remotes: Remotes) -> String? {
        let inside = FileManager.default.enumerator(atPath: scratch)
        while let name = inside?.nextObject() as? String {
            guard (name as NSString).lastPathComponent == ".git" else { continue }
            let git = scratch + "/" + name, folder = (git as NSString).deletingLastPathComponent
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: git, isDirectory: &isFolder) else { continue }
            if !isFolder.boolValue { return "A worktree is inside it." }
            inside?.skipDescendants()
            // A repository that can't be asked counts as one with work in it.
            let dirty = Log.store.attempt("asking about \(folder)") { try Git.isDirty(folder, remotes: remotes) }
            if dirty != false { return "It holds uncommitted work." }
        }
        return nil
    }
}
