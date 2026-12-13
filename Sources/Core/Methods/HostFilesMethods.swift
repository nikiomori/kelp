import Foundation

/// Lists a folder on a server (`host`), over the connection that is already open: Kelp never dials a host by itself.
/// `path` is a full path there or one from the home ("~", "~/logs"). When it names a file, the file's folder is listed.
/// With `above`, the folders over it are listed as well, up to "/", so a tree can open down to it in one trip.
public struct HostFoldersRead: InternalMethod {
    public static let name = "host.folders"
    public typealias Result = HostListing
    public var host: String, path: String, above: Bool?
    public init(host: String, path: String, above: Bool? = nil) {
        self.host = host
        self.path = path
        self.above = above
    }
}

/// Folders on a server, as the user signed in there sees them.
public struct HostListing: Codable, Sendable, Equatable {
    /// The path asked for, in full.
    public var path: String
    /// Who is signed in.
    public var user: String
    /// The folder asked for (or the asked file's), then the folders over it when they were asked for.
    public var folders: [Folder]
    public init(path: String, user: String, folders: [Folder]) {
        self.path = path
        self.user = user
        self.folders = folders
    }

    public struct Folder: Codable, Sendable, Equatable {
        public var path: String
        /// What is in it, folders first, then by name. nil when `user` may not look inside.
        public var entries: [Entry]?
        public init(path: String, entries: [Entry]?) {
            self.path = path
            self.entries = entries
        }
    }

    public struct Entry: Codable, Sendable, Equatable {
        /// What the entry is. A link is what it leads to; one that leads nowhere, a device or a pipe is `other`.
        public enum Kind: String, Codable, Sendable, CaseIterable { case folder, file, other }
        public var name: String, kind: Kind
        public var bytes: Int
        /// When it last changed, in seconds since 1970.
        public var modified: Double
        public var owner: String, group: String
        /// The permission bits (0o644).
        public var mode: Int
        /// Whether the user signed in may open it.
        public var readable: Bool
        public init(
            name: String, kind: Kind, bytes: Int = 0, modified: Double = 0, owner: String = "root",
            group: String = "root", mode: Int = 0o644, readable: Bool = true
        ) {
            self.name = name
            self.kind = kind
            self.bytes = bytes
            self.modified = modified
            self.owner = owner
            self.group = group
            self.mode = mode
            self.readable = readable
        }
    }
}

/// Copies a server's file to this Mac to show it, over the open connection, and returns where the copy is. Like
/// `files.fetch`, it refuses what isn't a file and what is too big to open. With `tail`, it copies only the file's last
/// bytes, from the start of a line, whatever the file's size: the end of a long log.
public struct HostFileRead: InternalMethod {
    public static let name = "host.file"
    public struct Result: Codable, Sendable, Equatable {
        public var copy: String
        /// Whether the copy is text an editor can show.
        public var text: Bool
        public init(copy: String, text: Bool) {
            self.copy = copy
            self.text = text
        }
    }
    public var host: String, path: String, tail: Int?
    public init(host: String, path: String, tail: Int? = nil) {
        self.host = host
        self.path = path
        self.tail = tail
    }
}

/// Downloads a server's file of any size to `to`, a full path on this Mac the user chose, over the open connection.
/// What is at `to` is replaced only once the whole file is here. `id` names the download for `host.download.cancel`.
public struct HostDownload: InternalMethod {
    public static let name = "host.download"
    public typealias Result = Done
    public var host: String, path: String, to: String, id: String
    public init(host: String, path: String, to: String, id: String) {
        self.host = host
        self.path = path
        self.to = to
        self.id = id
    }
    /// No timeout: a backup takes as long as it takes, and Cancel ends it.
    public static var timeout: TimeInterval? { nil }
}

/// Stops the download `id`, which then fails and leaves nothing behind.
public struct HostDownloadCancel: InternalMethod {
    public static let name = "host.download.cancel"
    public typealias Result = Done
    public var id: String
    public init(id: String) { self.id = id }
}
