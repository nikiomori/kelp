import Foundation

/// One of the user's OpenBot agents (a "bot"), as Kelp shows it: a face at the sidebar's foot and a chat. The bot runs
/// in OpenBot. Its chat here is a session of the agent `openbot:<id>`, in no workspace, which kelpd drives.
public struct Bot: Codable, Sendable, Equatable, Identifiable {
    public struct Routine: Codable, Sendable, Equatable, Identifiable {
        public var id: String, name: String
        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }
    /// Its id in OpenBot.
    public var id: String
    public var name: String
    /// What it is, in the user's words ("Code reviewer").
    public var title: String?
    /// The `#rrggbb` color of its tile. nil takes one from the name.
    public var color: String?
    /// The id of the model it runs, which only OpenBot changes.
    public var model: String?
    /// What it does on a schedule, and when asked.
    public var routines: [Routine]?
    public init(
        id: String, name: String, title: String? = nil, color: String? = nil, model: String? = nil,
        routines: [Routine]? = nil
    ) {
        self.id = id
        self.name = name
        self.title = title
        self.color = color
        self.model = model
        self.routines = routines
    }

    static let scheme = "openbot:"
    /// The id of the agent its chats run (`Session.agent`).
    public var agent: String { Self.scheme + id }
    /// Its chat in OpenBot's own window.
    public static func link(_ id: String) -> URL? {
        var link = URLComponents()
        (link.scheme, link.host, link.path) = ("openbot", "chat", "/local/" + id)
        return link.url
    }
    /// The bot an agent's id stands for. nil for any other agent.
    public static func id(ofAgent agent: String?) -> String? {
        agent.flatMap { $0.hasPrefix(scheme) ? String($0.dropFirst(scheme.count)) : nil }
    }
}

extension Session {
    /// The bot that answers in this chat, by its id in OpenBot. nil for any other session.
    public var bot: String? { Bot.id(ofAgent: agent) }
    /// Whether this is the user's own chat with a bot, which is in no project. A job an agent gave the bot isn't.
    public var isBotChat: Bool { bot != nil && parent == nil }
}

/// The bots OpenBot lets programs on this Mac talk to, in its order.
public struct BotsEvent: RPCEvent, Equatable {
    public static let name = "event.bots"
    public var bots: [Bot]
    /// Whether OpenBot runs. While it doesn't, the chats can be read, and a message starts it.
    public var open: Bool
    /// The bots that let no program in, by name and color only, to connect them from.
    public var others: [Bot]?
    /// Whether one of them all works, by OpenBot's files: closing OpenBot would end that.
    public var busy: Bool?
    public init(bots: [Bot], open: Bool, others: [Bot]? = nil, busy: Bool? = nil) {
        self.bots = bots
        self.open = open
        self.others = others
        self.busy = busy
    }
    /// The bot of this id, whether it lets programs in or not.
    public func bot(_ id: String) -> Bot? { (bots + (others ?? [])).first { $0.id == id } }
}
