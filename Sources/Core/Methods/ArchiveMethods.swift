import Foundation

/// Lists what is inside the archive at `path` (`ArchiveName`), without unpacking it.
public struct FilesArchive: InternalMethod {
    public static let name = "files.archive"
    public struct Result: Codable, Sendable, Equatable {
        public var entries: [ArchiveEntry]
        /// What kept the archive from being listed, or from being listed whole.
        public var problem: ArchiveProblem?
        public init(entries: [ArchiveEntry], problem: ArchiveProblem? = nil) {
            self.entries = entries
            self.problem = problem
        }
    }
    public var path: String
    public init(path: String) { self.path = path }
}

/// A file, a folder or a link in an archive.
public struct ArchiveEntry: Codable, Sendable, Equatable {
    /// Its path in the archive. A folder's ends with "/".
    public var path: String
    /// Its size once unpacked. 0 for a folder and for a link.
    public var bytes: Int
    /// The file in the archive that holds what it shows: itself, or for a link the one it leads to. nil for a folder,
    /// and for a link that leads to no file in the archive.
    public var source: String?
    public init(path: String, bytes: Int = 0, source: String? = nil) {
        self.path = path
        self.bytes = bytes
        self.source = source
    }
}

/// Why an archive's list is short or missing.
public enum ArchiveProblem: String, Codable, Sendable, CaseIterable {
    /// The archive ends too early or is damaged, so only the entries before that are listed.
    case damaged
    /// It holds more than Kelp lists, so only the first entries are.
    case tooLong
    /// It can't be read at all.
    case unreadable
    /// It is packed with Zstandard, which macOS reads only once the `zstd` program is installed.
    case needsZstd
}

/// Takes one file out of the archive at `path` to show it, and returns where the copy is (`ArchiveCopies`). `member` is
/// an entry's `source`. Like `files.fetch`, it refuses what is too big to open. Returns null when the archive is locked
/// and `password` is missing or wrong. `id` names the work for `files.archive.cancel`.
public struct FilesArchiveOpen: InternalMethod {
    public static let name = "files.archive.open"
    public typealias Result = String?
    public var path: String, member: String, password: String?, id: String
    public init(path: String, member: String, password: String? = nil, id: String) {
        self.path = path
        self.member = member
        self.password = password
        self.id = id
    }
    /// No timeout: the file may be the last of a big archive, and Cancel ends it.
    public static var timeout: TimeInterval? { nil }
}

/// Unpacks the archive at `path` into a new folder beside it, and returns the folder. It is named after the archive, or
/// is the one folder the archive holds, as in Finder, and nothing there is written over. `bytes` is the size of all the
/// entries: without room for them, nothing is unpacked. Returns null when the archive is locked and `password` is
/// missing or wrong. `id` names the work for `files.archive.cancel`.
public struct FilesArchiveUnpack: InternalMethod {
    public static let name = "files.archive.unpack"
    public typealias Result = String?
    public var path: String, bytes: Int, password: String?, id: String
    public init(path: String, bytes: Int, password: String? = nil, id: String) {
        self.path = path
        self.bytes = bytes
        self.password = password
        self.id = id
    }
    /// No timeout: a big archive takes as long as it takes, and Cancel ends it.
    public static var timeout: TimeInterval? { nil }
}

/// Stops the opening or unpacking `id`, which then fails and leaves nothing behind.
public struct FilesArchiveCancel: InternalMethod {
    public static let name = "files.archive.cancel"
    public typealias Result = Done
    public var id: String
    public init(id: String) { self.id = id }
}

/// The archives Kelp lists, by how their names end.
public enum ArchiveName {
    private static let endings = [
        ".zip", ".jar", ".7z", ".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz", ".tar.xz", ".txz", ".tar.zst", ".tzst"
    ]

    /// The archive's name without its ending ("site" for site.tar.gz), or nil for a file that isn't an archive.
    public static func stem(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent, lower = name.lowercased()
        guard let ending = endings.first(where: { lower.hasSuffix($0) }), lower.count > ending.count else { return nil }
        return String(name.dropLast(ending.count))
    }
}

/// The copies on this Mac of files taken out of archives, which tabs and Quick Look show.
public enum ArchiveCopies {
    private static let folderName = "kelp-archives"

    /// Where they are kept, in the temporary folder, which the system empties: a folder for each copy, with the
    /// archive's name in it and then the file's path in the archive.
    public static var folder: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(folderName) }

    /// For the copy at `path`: the name of the archive it came from, and the folder that the path in it starts at, so a
    /// tab reads "site.zip › css › a.css". nil for any other file.
    public static func origin(_ path: String) -> (archive: String, root: String)? {
        guard path.contains("/\(folderName)/") else { return nil }
        let plain = { (p: String) in p.hasPrefix("/private/") ? String(p.dropFirst("/private".count)) : p }
        let parts = Paths.relative(plain(path), to: plain(folder.path))?.split(separator: "/") ?? []
        guard parts.count > 2 else { return nil }
        let inside = parts.dropFirst().joined(separator: "/")
        return (String(parts[1]), String(path.dropLast(inside.count + 1)))
    }
}
