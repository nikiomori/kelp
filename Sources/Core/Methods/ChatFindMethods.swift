import Foundation

/// Finds `query` in what was said in any chat with an agent on this Mac, for ⌘P: also in chats that have no row in
/// Kelp. Shorter than three letters it finds nothing.
public struct ChatFind: InternalMethod {
    public static let name = "chat.find"
    public var query: String
    /// Answers once every chat is read, which takes some seconds the first time.
    public var whole: Bool?
    public init(query: String, whole: Bool? = nil) {
        self.query = query
        self.whole = whole
    }

    public struct Result: Codable, Sendable, Equatable {
        /// One for each chat, the words said last first.
        public var chats: [ChatHit]
        /// Some chats aren't read yet, so there may be more (`whole`).
        public var isReading: Bool
        public init(chats: [ChatHit], isReading: Bool) {
            self.chats = chats
            self.isReading = isReading
        }
    }
}

/// A chat with what was looked for: the newest line in it that has the words, cut to the part around them.
public struct ChatHit: Codable, Sendable, Equatable {
    public var agent: String, id: String, title: String
    public var line: String, isUsers: Bool, at: Date
    /// Its row, when it has one.
    public var session: String?
    public init(agent: String, id: String, title: String, line: String, isUsers: Bool, at: Date, session: String?) {
        self.agent = agent
        self.id = id
        self.title = title
        self.line = line
        self.isUsers = isUsers
        self.at = at
        self.session = session
    }
}

/// Opens a chat that `chat.find` found, to be read: it gets a row, and its agent starts once it is written to.
public struct ChatOpen: InternalMethod {
    public static let name = "chat.open"
    public typealias Result = Session
    public var agent: String, id: String
    public init(agent: String, id: String) {
        self.agent = agent
        self.id = id
    }
}
