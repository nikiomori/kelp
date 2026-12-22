import Foundation

/// What cleaning by itself last did in a project, which the Disk Usage tab and the Files footer say.
public struct AutoClean: Codable, Sendable, Equatable {
    public struct Cleaned: Codable, Sendable, Equatable {
        /// `bytes` is what the parts that went took, those in the Trash included.
        public var at: Date, bytes: Int, builds: Int, scratch: Int
        /// The builds that were due and stayed because they are in use.
        public var inUse: Int
        /// The parts that stayed for another reason, and the first one's reason.
        public var kept: Int, why: String?
        public init(
            at: Date, bytes: Int, builds: Int, scratch: Int, inUse: Int = 0, kept: Int = 0, why: String? = nil
        ) {
            (self.at, self.bytes, self.builds, self.scratch) = (at, bytes, builds, scratch)
            (self.inUse, self.kept, self.why) = (inUse, kept, why)
        }
    }
    public struct Failed: Codable, Sendable, Equatable {
        public var at: Date, why: String
        public init(at: Date, why: String) { (self.at, self.why) = (at, why) }
    }
    /// The last clean that took something.
    public var cleaned: Cleaned?
    /// Set while the last try failed.
    public var failed: Failed?
    public init(cleaned: Cleaned? = nil, failed: Failed? = nil) { (self.cleaned, self.failed) = (cleaned, failed) }
}

extension Repo {
    /// The UI state key that lists the projects Kelp doesn't clean by itself. The value is a list of project ids, and
    /// only Kelp's window sets it (`state.set`).
    public static let notCleanedKey = "disk.notCleaned"
}

/// Returns what cleaning by itself last did in the project. Both parts are nil when it never did anything there.
public struct RepoAutoClean: InternalMethod {
    public static let name = "repo.autoClean"
    public typealias Result = AutoClean
    public var id: String
    public init(id: String) { self.id = id }
}
