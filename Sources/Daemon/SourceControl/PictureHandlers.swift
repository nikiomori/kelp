import Core
import Foundation
import GitKit

extension GitPicture: Handled {
    func handle(_ scm: SourceControl) throws -> Result {
        let folder =
            try session.map { try scm.turnDiff(session: $0, turn: turn).folder }
            ?? scm.store.gitPlace(named: id).path
        let (repo, name) = try scm.place(folder, file), files = FileService(remotes: scm.remotes)
        let path: String
        if let blob {
            guard let data = try Git.blob(blob, cwd: repo, remotes: scm.remotes) else { return .init(missing: .gone) }
            if let oid = LFSPointer.oid(data) { return try Self.lfs(oid, repo, files) }
            path = try Self.keep(data, blob, name)
        } else {
            path = try files.fetch(repo + "/" + name)
            if let oid = LFSPointer.oid(atPath: path) { return try Self.lfs(oid, repo, files) }
        }
        return .init(path: path)
    }

    /// The picture that Git LFS downloaded for `oid`, in the repository's own store.
    /// Limit: the store's usual place; a repository that moved it with `lfs.storage` reads as not downloaded.
    private static func lfs(_ oid: String, _ repo: String, _ files: FileService) throws -> Result {
        let git = try Git.line(
            ["rev-parse", "--path-format=absolute", "--git-common-dir"], cwd: repo, remotes: files.remotes)
        let object = "\(git)/lfs/objects/\(oid.prefix(2))/\(oid.dropFirst(2).prefix(2))/\(oid)"
        do {
            let path = try files.fetch(repo, other: object)
            return FileManager.default.fileExists(atPath: path) ? .init(path: path) : .init(missing: .lfs)
        } catch let error as RPCError where error.code == RPCError.invalidParams("").code {
            return .init(missing: .lfs)   // it isn't on the host
        }
    }

    /// Writes a blob to the temporary folder, which the system empties, and returns where. A blob never changes, so
    /// one written before is used again.
    private static func keep(_ data: Data, _ blob: String, _ name: String) throws -> String {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("kelp-pictures/\(blob)")
        let copy = folder.appendingPathComponent((name as NSString).lastPathComponent)
        if FileManager.default.fileExists(atPath: copy.path) { return copy.path }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: copy, options: .atomic)
        return copy.path
    }
}

/// The small text file Git LFS keeps in git in place of a big one.
enum LFSPointer {
    /// The hash of the file the pointer stands for, or nil when `data` is no pointer.
    static func oid(_ data: Data) -> String? {
        guard data.count < 1024, let text = String(data: data, encoding: .utf8),
            text.hasPrefix("version https://git-lfs.github.com/spec/")
        else { return nil }
        let mark = "oid sha256:"
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix(mark) }) else { return nil }
        let oid = line.dropFirst(mark.count)
        return oid.utf8.count == 64 && oid.utf8.allSatisfy { isxdigit(Int32($0)) != 0 } ? String(oid) : nil
    }

    /// Reads only a file as small as a pointer is.
    static func oid(atPath path: String) -> String? {
        var st = stat()
        guard stat(path, &st) == 0, st.st_size < 1024 else { return nil }
        return FileManager.default.contents(atPath: path).flatMap(oid)
    }
}
