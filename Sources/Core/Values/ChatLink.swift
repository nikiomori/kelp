import Foundation

/// A chat's link, as Copy Link copies it and a prompt shows it: "[Sync retries](kelp://session/3F2A91C4)". The start of
/// the id is enough to find the chat, as in the CLI, and keeps the link short.
public enum ChatLink {
    public static func text(title: String, id: String) -> String {
        // A bracket would end the name early, and a terminal cuts the link's word at one.
        let name = title.plainLine.filter { !"[]".contains($0) }
        return "[\(name)](\(address(id)))"
    }
    public static func address(_ id: String) -> String { "kelp://session/\(id.prefix(8))" }

    /// The id, or the start of one, that `link` names, alone or in its Markdown. nil for any other text.
    public static func target(_ link: String) -> String? {
        link.wholeMatch(of: /(?:\[.*\]\()?kelp:\/\/session\/([A-Za-z0-9-]+)[).,:;!?'"]*/).map { String($0.1) }
    }
}

extension Session {
    /// Whether `start` begins the chat's id, or one it had before a restart, as a link copied then says it.
    public func goes(by start: String) -> Bool { ([id] + (was ?? [])).contains { $0.hasPrefix(start) } }
}
