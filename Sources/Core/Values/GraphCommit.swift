import Foundation

/// One row of the commit graph (VS Code's Source Control Graph). Lines are lane pairs:
/// `top` runs from the row's top edge (lane `[0]`) to its middle (lane `[1]`), `bottom` from the middle to the bottom edge.
public struct GraphCommit: Codable, Sendable, Equatable {
    public var hash: String
    public var parents: [String]
    public var author: String
    public var date: Double
    public var subject: String
    /// A merged pull request's title, which its merge's subject ("Merge pull request #12 from…") leaves out.
    public var title: String?
    /// `git log %D` items: "HEAD -> main", "origin/main", "tag: v1.0".
    public var refs: [String]
    public var lane: Int
    public var top: [[Int]]
    public var bottom: [[Int]]
    /// The line the commit is on. A line keeps its number from its tip down its first parents, whatever lane it runs
    /// in, and 0 is the branch checked out. Nil from a daemon that doesn't say; the lane's number stands in then.
    public var line: Int?
    /// The lines of `top` and of `bottom`, in their order.
    public var topLines: [Int]?
    public var bottomLines: [Int]?
    /// Lines that hold no lane, their other end being too many rows away: those that run out under the commit on
    /// their way to a parent, and the one that comes back to it from a child far above.
    public var cutOut: [GraphCut]?
    public var cutIn: Int?
    public init(
        hash: String, parents: [String], author: String, date: Double, subject: String, refs: [String], lane: Int,
        top: [[Int]], bottom: [[Int]], line: Int? = nil, topLines: [Int]? = nil, bottomLines: [Int]? = nil,
        cutOut: [GraphCut]? = nil, cutIn: Int? = nil, title: String? = nil
    ) {
        self.hash = hash
        self.parents = parents
        self.author = author
        self.date = date
        self.subject = subject
        self.refs = refs
        self.lane = lane
        self.top = top
        self.bottom = bottom
        self.line = line
        self.topLines = topLines
        self.bottomLines = bottomLines
        self.cutOut = cutOut
        self.cutIn = cutIn
        self.title = title
    }
}

/// A line cut under its commit. To the first parent it ran straight down; another parent's came in from the side.
/// `to` is the parent it leads to, where its other end is.
public struct GraphCut: Codable, Sendable, Equatable {
    public var first: Bool
    public var line: Int
    public var to: String?
    public init(first: Bool, line: Int, to: String? = nil) {
        self.first = first
        self.line = line
        self.to = to
    }
}
