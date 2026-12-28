/// What an agent did in a run of tools, counted, for a line such as "Searched for 2 patterns, read 4 files".
public struct ChatDeed: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case searched, read, edited, ran, artifacts, agents, tools
        /// It waits to be allowed to edit them, or to run them.
        case wants, wantsRun
    }
    public var kind: Kind, count: Int
    /// The files, where their names say more than how many they are.
    public var names: [String]?

    public init(_ kind: Kind, _ count: Int, names: [String]? = nil) {
        (self.kind, self.count, self.names) = (kind, count, names)
    }
}
