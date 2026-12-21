import Foundation

/// The lock files whose packages Kelp reads, by the name each has.
public enum LockFile: String, Sendable, CaseIterable {
    case npm = "package-lock.json"
    case cargo = "Cargo.lock"
    case swift = "Package.resolved"

    public init?(path: String) { self.init(rawValue: (path as NSString).lastPathComponent) }

    /// The file where the project names the packages it asks for.
    public var manifest: String {
        switch self {
        case .npm: "package.json"
        case .cargo: "Cargo.toml"
        case .swift: "Package.swift"
        }
    }
}

/// A package that a lock file has in another version than before.
public struct PackageChange: Codable, Sendable, Equatable {
    public var name: String
    /// The version before, nil for a package that was added.
    public var old: String?
    /// The version now, nil for a package that was removed. The same as `old` when only the contents changed.
    public var new: String?
    /// Whether the project itself asks for the package, not another package. Nil where the lock file doesn't say.
    public var chosen: Bool?
    public init(name: String, old: String? = nil, new: String? = nil, chosen: Bool? = nil) {
        self.name = name
        self.old = old
        self.new = new
        self.chosen = chosen
    }

    /// The same version has another hash: its contents were changed after it was published.
    public var rehashed: Bool { old == new }
    /// The version's first number changed, which may break what uses the package.
    public var major: Bool {
        guard let old, let new else { return false }
        let first = { (version: String) in version.prefix { $0 != "." } }
        return first(old) != first(new) && first(old).allSatisfy(\.isNumber) && first(new).allSatisfy(\.isNumber)
    }
    /// The change in a line of text, as a comment on it quotes it.
    public var summary: String {
        switch (old, new) {
        case (let old?, let new?): old == new ? "\(name) \(new), same version, new hash" : "\(name) \(old) → \(new)"
        case (nil, let new?): "\(name) \(new) added"
        case (let old?, nil): "\(name) \(old) removed"
        case (nil, nil): name
        }
    }
}

/// Compares the packages of a lock file's two sides in a diff of workspace `id`.
public struct GitPackages: InternalMethod {
    public static let name = "git.packages"
    public var id: String
    /// The lock file's path as the diff names it.
    public var file: String
    /// The blobs' hashes, as the diff's `index` line has them; nil for a side that isn't there.
    public var old: String?, new: String?
    /// The new side is the file as it is now, not a blob.
    public var live: Bool?
    /// The agent and the turn (`GitDiff.turn`) of a turn's diff, which may be of another folder.
    public var session: String?, turn: String?
    public init(
        id: String, file: String, old: String? = nil, new: String? = nil, live: Bool? = nil, session: String? = nil,
        turn: String? = nil
    ) {
        self.id = id
        self.file = file
        self.old = old
        self.new = new
        self.live = live
        self.session = session
        self.turn = turn
    }
    public struct Result: Codable, Sendable, Equatable {
        /// Nil when a side can't be read as a lock file (a merge conflict, an older format).
        public var changes: [PackageChange]?
        public init(changes: [PackageChange]? = nil) { self.changes = changes }
    }
}
