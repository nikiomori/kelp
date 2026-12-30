import Foundation

// The editor that lets the user comment on a page from claude.ai, and change a canvas by hand, in a tab: Open Artifacts
// (Apache-2.0), one version that a Kelp release names. kelpd downloads it when the user asks and runs it while such a
// page is open. It works on a copy in Kelp's home, never on the page on claude.ai: comments and changes go to an agent.

/// Whether the editor is on this Mac, and what is still to download, in bytes (Node too, when this Mac has none that
/// runs it).
public struct PageEditorCheck: InternalMethod {
    public static let name = "pageEditor.check"
    public struct Result: Codable, Equatable, Sendable {
        public var ready: Bool, bytes: Int
        public init(ready: Bool, bytes: Int) {
            self.ready = ready
            self.bytes = bytes
        }
    }
    public init() {}
}

/// Downloads the editor, checks it against the sums Kelp names, and puts it into Kelp's home. Every client hears how
/// far it has come (`PageEditorProgress`); calls made meanwhile wait for the same download.
public struct PageEditorGet: InternalMethod {
    public static let name = "pageEditor.get"
    public typealias Result = Done
    public init() {}
}

/// Removes the editor from this Mac, and the Node Kelp downloaded for it. The pages' copies stay, with the comments on
/// them and the changes that weren't sent.
public struct PageEditorRemove: InternalMethod {
    public static let name = "pageEditor.remove"
    public typealias Result = Done
    public init() {}
}

/// How far the editor's download has come, in bytes, a few times a second.
public struct PageEditorProgress: RPCEvent {
    public static let name = "event.pageEditorProgress"
    public var done: Int, total: Int
    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// Opens the page whose copy is in `folder` (the artifact's) in the editor. `agent` is what the page calls the agent
/// that takes its comments.
public struct PageEditorOpen: InternalMethod {
    public static let name = "pageEditor.open"
    /// A page open in the editor: its id, the address a web view loads (once, within two minutes), and what waits on it
    /// to be sent.
    public struct Result: Codable, Equatable, Sendable {
        public var view: String, address: String, news: PageNews
        public init(view: String, address: String, news: PageNews) {
            self.view = view
            self.address = address
            self.news = news
        }
    }
    public var folder: String, agent: String, dark: Bool
    public init(folder: String, agent: String, dark: Bool) {
        self.folder = folder
        self.agent = agent
        self.dark = dark
    }
}

/// Gives an open page Kelp's appearance.
public struct PageEditorLook: InternalMethod {
    public static let name = "pageEditor.look"
    public typealias Result = Done
    public var view: String, dark: Bool
    public init(view: String, dark: Bool) {
        self.view = view
        self.dark = dark
    }
}

/// Puts `text`, what the chat's agent said last, under each comment on the open page in `folder` that was sent to it
/// and has no answer, or without it that the answer is in the chat. A canvas always gets the latter: the code of its
/// boards can read what stands on it.
public struct PageEditorAnswer: InternalMethod {
    public static let name = "pageEditor.answer"
    public typealias Result = Done
    public var folder: String, text: String?
    public init(folder: String, text: String?) {
        self.folder = folder
        self.text = text
    }
}

/// The tab of an open page has closed. The editor stops with the last one.
public struct PageEditorClose: InternalMethod {
    public static let name = "pageEditor.close"
    public typealias Result = Done
    public var view: String
    public init(view: String) { self.view = view }
}

/// What waits on the page in `folder` for the user to send it: on a canvas the comments and the changes by hand. An
/// ordinary page's comments go to its agent as they are left (`PageEditorEvent`).
public struct PageEditorChanges: InternalMethod {
    public static let name = "pageEditor.changes"
    public typealias Result = PageNews
    public var folder: String
    public init(folder: String) { self.folder = folder }
}

/// These changes and the comments with these ids went to an agent, or the user doesn't want them sent: they wait no
/// more. The page's next version replaces the copy the changes were made in. With anything changed since, all changes
/// stay unsent, so nothing the agent wasn't told of is replaced.
public struct PageEditorSent: InternalMethod {
    public static let name = "pageEditor.sent"
    public typealias Result = Done
    public var folder: String, changes: [PageChange], comments: [String]
    public init(folder: String, changes: [PageChange] = [], comments: [String] = []) {
        self.folder = folder
        self.changes = changes
        self.comments = comments
    }
}

/// Puts the page's newer version in place of the copy with the user's changes, which are kept to be sent.
public struct PageEditorShowNewer: InternalMethod {
    public static let name = "pageEditor.showNewer"
    public typealias Result = Done
    public var folder: String
    public init(folder: String) { self.folder = folder }
}

/// What happened in an open page: the user left a comment on an ordinary one (`comment`, with the message for its
/// agent), or a canvas has something new to send (`waits`). `ended` says the editor stopped by itself, and its pages
/// have to be opened again.
public struct PageEditorEvent: RPCEvent {
    public static let name = "event.pageEditor"
    public enum Kind: String, Codable, CaseIterable, Sendable { case comment, waits, ended }
    public var folder: String, kind: Kind, text: String?
    public init(folder: String, kind: Kind, text: String? = nil) {
        self.folder = folder
        self.kind = kind
        self.text = text
    }
}
