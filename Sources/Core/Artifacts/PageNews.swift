import Foundation

/// A comment left on a page in the page editor.
public struct PageComment: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// The words, and what on the page they are about ("" for the page as a whole).
    public var words: String, place: String
    /// The file with what was drawn on the page beside the words.
    public var picture: String?
    /// Whether it stands on the page, where it can be deleted. A request typed elsewhere in the editor doesn't.
    public var isOnPage: Bool

    public init(id: String, words: String, place: String = "", picture: String? = nil, isOnPage: Bool = true) {
        self.id = id
        self.words = words
        self.place = place
        self.picture = picture
        self.isOnPage = isOnPage
    }

    fileprivate var line: String {
        (place.isEmpty ? "" : "On “\(place)”: ") + words + (picture.map { " (picture: \($0))" } ?? "")
    }
}

/// A change by hand to a canvas: the file, what in it (a board of canvas.json, a line of a text), and the change.
public struct PageChange: Codable, Equatable, Sendable {
    public var file: String, part: String, words: String
    public init(file: String, part: String = "", words: String) {
        self.file = file
        self.part = part
        self.words = words
    }
    public var line: String { file + (part.isEmpty ? "" : ", " + part) + ": " + words }
}

/// What was left on a page from claude.ai for an agent: comments, and on a canvas changes by hand. What the user reads
/// before a canvas's go and what the agent gets are both made of it.
public struct PageNews: Codable, Equatable, Sendable {
    /// The page's name, and its address on claude.ai ("" for one that isn't there).
    public var title: String, url: String
    public var comments: [PageComment], changes: [PageChange]
    /// True when an agent has published the page again since the copy with the changes was made. That version waits
    /// until they are sent or the user asks to see it (`PageEditorShowNewer`).
    public var newer: Bool
    /// Whether the changes are to a version older than the site's.
    public var isBehind: Bool

    public init(
        title: String = "", url: String = "", comments: [PageComment] = [], changes: [PageChange] = [],
        newer: Bool = false, isBehind: Bool = false
    ) {
        self.title = title
        self.url = url
        self.comments = comments
        self.changes = changes
        self.newer = newer
        self.isBehind = isBehind
    }

    public var isEmpty: Bool { comments.isEmpty && changes.isEmpty }

    /// What asks the agent to put it all on claude.ai.
    public var message: String {
        let page = "“\(title)”" + (url.isEmpty ? "" : " (\(url))")
        var parts: [String] = []
        func list(_ lines: [String]) { parts += lines.enumerated().map { "\($0.offset + 1). \($0.element)" } }
        if !changes.isEmpty {
            parts.append(
                "I changed the canvas \(page) by hand, in Kelp's copy of it. Put these changes on claude.ai with your "
                    + "artifact tools, and leave everything else on it as it is"
                    + (comments.isEmpty ? "." : ", apart from what my comments below ask for.")
                    + (isBehind
                        ? " It has a newer version than the one I changed: read what is there now, and put my "
                            + "changes into it." : ""))
            list(changes.map(\.line))
        }
        if !comments.isEmpty {
            parts.append("Comments on \(page), left on Kelp's copy of the page:")
            list(comments.map(\.line))
            parts.append(
                "Change the page on claude.ai with your artifact tools, and only what the comments ask for"
                    + (changes.isEmpty ? "" : ", besides my changes above")
                    + ". The comments aren't on claude.ai, so answer here in the chat.")
        }
        return parts.joined(separator: "\n\n")
    }
}
