import Foundation

// Once a task's pull request can be merged, the manager looks at it, against what the user said OK to, and what it
// found right goes in by itself (`SettingKeys.overviewMerges`).

/// The manager's look at a task's pull request, and how far its merge is.
public struct TreeCheck: Codable, Sendable, Equatable {
    /// How often the work goes back to its agent before the user is asked.
    public static let most = 3

    /// The commit it looks at. No other one is merged on its word.
    public var head: String, asked = Date()
    /// The parts of the change it hasn't looked at yet, nil before it looked at any. It can't be right while there are
    /// some.
    public var unread: [Int]?
    /// What it saw, once it found it right, and when. From then on the pull request stands in line.
    public var words: String?, at: Date?
    /// How often the work went back: on the manager's word, or because its checks failed together with others'.
    public var tries = 0
    /// When it went back as of this commit.
    public var back: Date?
    /// Whether the user merges this commit after all.
    public var isUsers = false
    /// How many of its checks passed, and how long they took, in seconds.
    public var passed = 0, took: TimeInterval?
    /// The joint pull request it goes in with, and when that one's checks should be through.
    public var joint: Int?, ends: Date?
    /// The pull request that goes in before it, because both change the same lines.
    public var after: Int?

    public init(head: String) { self.head = head }

    /// The manager was shown a part of the change.
    public mutating func saw(_ part: Int, of count: Int) {
        unread = (unread ?? Array(1...count)).filter { $0 != part }
    }
}

/// What a task's pull request changes, and when it was opened.
public struct TreeBuilt: Codable, Sendable, Equatable {
    public var files: Int, added: Int, removed: Int, at: Date?
    public init(files: Int, added: Int, removed: Int, at: Date?) {
        (self.files, self.added, self.removed, self.at) = (files, added, removed, at)
    }
}

/// How a task's work looks: pictures from before and after, and a video of it in use, each where there is one.
public struct TreeProof: Codable, Sendable, Equatable {
    public var before: String?, after: String?, video: String?
    public var made = Date()
    public init(before: String? = nil, after: String? = nil, video: String? = nil) {
        (self.before, self.after, self.video) = (before, after, video)
    }
}

extension TreeTask {
    /// Whether the manager found its pull request right, so it goes in as soon as it can.
    public var isInLine: Bool { state == .merging && check?.words != nil }
    /// Whether anybody but the user is at it: its agent, or the manager with its pull request.
    public var isAtWork: Bool { state == .working || state == .merging }
}

extension TaskTree {
    /// Takes in what the manager says of a task's pull request as of `commit`: it is right, or the work goes back.
    /// Only the commit it was asked about counts, because the agent may have pushed another one since.
    public mutating func judge(_ id: String, commit: String, right: Bool, words: String) throws {
        try open()
        let at = try index(id)
        guard tasks[at].state == .merging, var check = tasks[at].check, check.words == nil, commit.count >= 7,
            check.head.hasPrefix(commit)
        else {
            throw RPCError.refused("“\(id)” waits for no look at that commit. You are told when there is one.")
        }
        guard !words.allSatisfy(\.isWhitespace) else {
            throw RPCError.invalidParams(right ? "Say in a line what you saw." : "Say what has to change.")
        }
        guard !right || check.unread == [] else {
            throw RPCError.refused(
                "You haven't looked at all of it yet: `kelp tree review \(self.id.prefix(8)) \(id) --part "
                    + "\(check.unread?.first ?? 1)`")
        }
        if right {
            (check.words, check.at) = (words, Date())
        } else {
            (check.back, check.tries) = (Date(), check.tries + 1)
        }
        (tasks[at].check, tasks[at].state) = (check, right ? .merging : .working)
    }
}
