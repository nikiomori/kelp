import Foundation

/// Finds one side of a changed picture in a diff of workspace `id`: git's blob, or with no `blob`, the file as it is
/// now. The picture is in a file on this Mac, whose path the result has. A Git LFS pointer stands for the picture it
/// names.
public struct GitPicture: InternalMethod {
    public static let name = "git.picture"
    public var id: String
    /// The picture's path as the diff names it.
    public var file: String
    /// The blob's hash, as the diff's `index` line has it.
    public var blob: String?
    /// The agent and the turn (`GitDiff.turn`) of a turn's diff, which may be of another folder.
    public var session: String?, turn: String?
    public init(id: String, file: String, blob: String? = nil, session: String? = nil, turn: String? = nil) {
        self.id = id
        self.file = file
        self.blob = blob
        self.session = session
        self.turn = turn
    }
    public enum Missing: String, Codable, Sendable, CaseIterable {
        case lfs   // only its Git LFS pointer is here; the picture wasn't downloaded
        case gone   // the repository doesn't have the blob
    }
    public struct Result: Codable, Sendable, Equatable {
        public var path: String?, missing: Missing?
        public init(path: String? = nil, missing: Missing? = nil) {
            self.path = path
            self.missing = missing
        }
    }
}
