import Core
import Foundation
import GitKit

/// Reads the versions of a file that a diff names.
struct DiffFiles {
    typealias Place = (_ id: String, _ session: String?, _ turn: String?, _ file: String) throws -> (
        folder: String, file: String
    )
    let files: FileService
    let place: Place   // the repository a diff's file is in, and its path there (`SourceControl.diffPlace`)
    init(_ files: FileService, _ place: @escaping Place) {
        self.files = files
        self.place = place
    }
}

extension GitPicture: Handled {
    func handle(_ diff: DiffFiles) throws -> Result {
        let (repo, name) = try diff.place(id, session, turn, file), files = diff.files
        let path: String
        if let blob {
            guard let data = try Git.blob(blob, cwd: repo, remotes: files.remotes) else { return .init(missing: .gone) }
            if let oid = LFSPointer.oid(data) { return try Self.lfs(oid, name, repo, files) }
            path = try Self.keep(blob, name) { try data.write(to: $0) }
        } else {
            path = try files.fetch(repo + "/" + name)
            if let oid = LFSPointer.oid(atPath: path) { return try Self.lfs(oid, name, repo, files) }
        }
        return .init(path: path)
    }

    /// The picture that Git LFS downloaded for `oid`, in the repository's own store.
    /// Limit: the store's usual place; a repository that moved it with `lfs.storage` reads as not downloaded.
    private static func lfs(_ oid: String, _ name: String, _ repo: String, _ files: FileService) throws -> Result {
        let git = try Git.line(
            ["rev-parse", "--path-format=absolute", "--git-common-dir"], cwd: repo, remotes: files.remotes)
        let object = "\(git)/lfs/objects/\(oid.prefix(2))/\(oid.dropFirst(2).prefix(2))/\(oid)"
        do {
            let path = try files.fetch(repo, other: object)
            guard FileManager.default.fileExists(atPath: path) else { return .init(missing: .lfs) }
            // The store names a file by its hash alone, which says nothing of how to open it.
            return .init(path: try keep(oid, name) { try FileManager.default.copyItem(atPath: path, toPath: $0.path) })
        } catch let error as RPCError where error.code == RPCError.invalidParams("").code {
            return .init(missing: .lfs)   // it isn't on the host
        }
    }

    /// Has `write` put the version `id` in Kelp's folder of them (`versions`), and returns where. A version never
    /// changes, so one kept before is used again, and no app it is opened in may write to it.
    private static func keep(_ id: String, _ name: String, _ write: (URL) throws -> Void) throws -> String {
        let folder = versions.appendingPathComponent(id)
        let copy = folder.appendingPathComponent((name as NSString).lastPathComponent)
        if FileManager.default.fileExists(atPath: copy.path) { return copy.path }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appendingPathComponent(UUID().uuidString)   // it takes its name once it is whole
        try write(part)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: part.path)
        guard rename(part.path, copy.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return copy.path
    }
}

extension SourceControl {
    /// The repository and the path in it of a `file` that a diff names, in a workspace's diff or a turn's.
    func diffPlace(_ id: String, _ session: String?, _ turn: String?, _ file: String) throws -> (
        folder: String, file: String
    ) {
        let folder =
            try session.map { try turnDiff(session: $0, turn: turn).folder } ?? store.gitPlace(named: id).path
        return try place(folder, file)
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
