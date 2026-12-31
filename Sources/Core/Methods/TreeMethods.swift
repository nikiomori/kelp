import Foundation

// A goal of the user's and the tasks made of it (`TaskTree`), behind `kelp tree`. The user begins a tree, says OK,
// answers and ends it. Agents Overview's agent makes the tasks, and kelpd starts them.

/// The trees that aren't over, and those over in the last two weeks, the newest first.
public struct TreeList: RPCMethod {
    public static let name = "tree.list"
    public typealias Result = [TaskTree]
    public var repoId: String?
    public init(repoId: String? = nil) { self.repoId = repoId }
}

/// Every tree `tree.list` gives, sent whenever one of them changes.
public struct TreesEvent: RPCEvent, Equatable {
    public static let name = "event.trees"
    public var trees: [TaskTree]
    public init(trees: [TaskTree]) { self.trees = trees }
}

/// Begins a tree for what the user wants, and gives it to Agents Overview's agent to split into tasks. `after` is the
/// tree that ended and lacks something, which these words are about. `files` are the pictures the user put with them,
/// of which Kelp keeps copies, here as in `TreeSay` and `TreeAnswer`.
public struct TreeNew: RPCMethod {
    public static let name = "tree.new"
    public typealias Result = TaskTree
    public var repoId: String, words: String, after: String?, files: [String]?
    public init(repoId: String, words: String, after: String? = nil, files: [String]? = nil) {
        (self.repoId, self.words, self.after, self.files) = (repoId, words, after, files)
    }
}

/// Begins a tree for what the user asked for in Agents Overview's chat, which its agent makes itself. Its tasks wait
/// for the user's OK as any tree's do. `words` are the user's own.
public struct TreeBegin: RPCMethod {
    public static let name = "tree.begin"
    public typealias Result = TaskTree
    public var repoId: String, title: String, words: String
    public init(repoId: String, title: String, words: String) {
        (self.repoId, self.title, self.words) = (repoId, title, words)
    }
}

/// Gives a tree's agent the user's words about it: what to add or change. With no words it plans anew what hasn't
/// started. With a `task` they are about that one's draft.
public struct TreeSay: RPCMethod {
    public static let name = "tree.say"
    public typealias Result = TaskTree
    public var id: String, words: String, task: String?, files: [String]?
    public init(id: String, words: String, task: String? = nil, files: [String]? = nil) {
        (self.id, self.words, self.task, self.files) = (id, words, task, files)
    }
}

/// Gives a tree its short name (`TaskTree.title`).
public struct TreeName: RPCMethod {
    public static let name = "tree.name"
    public typealias Result = TaskTree
    public var id: String, title: String
    public init(id: String, title: String) { (self.id, self.title) = (id, title) }
}

/// The user's OK for the tasks of a tree as they were at `revision` (`TaskTree.revision`): from now on they start by
/// themselves. Refused when the tasks have changed since. In the same step it takes out the tasks in `without` and
/// gives `answers`, by the questions' numbers, so nothing changes between the user's look and their OK.
public struct TreeAllow: RPCMethod {
    public static let name = "tree.allow"
    public typealias Result = TaskTree
    public var id: String, revision: Int, without: [String]?, answers: [Int: String]?
    public init(id: String, revision: Int, without: [String]? = nil, answers: [Int: String]? = nil) {
        (self.id, self.revision, self.without, self.answers) = (id, revision, without, answers)
    }
}

/// Holds a tree (`paused`), lets it go on (`running`), ends it (`stopped`), or keeps one that hasn't started for later
/// (`later`). A task at work goes on in its chat.
public struct TreeTurn: RPCMethod {
    public static let name = "tree.turn"
    public typealias Result = TaskTree
    public var id: String, state: TaskTree.State
    public init(id: String, state: TaskTree.State) { (self.id, self.state) = (id, state) }
}

/// The user's answer to a question of the tree (`TreeQuestion.id`).
public struct TreeAnswer: RPCMethod {
    public static let name = "tree.answer"
    public typealias Result = TaskTree
    public var id: String, question: Int, words: String, files: [String]?
    public init(id: String, question: Int, words: String, files: [String]? = nil) {
        (self.id, self.question, self.words, self.files) = (id, question, words, files)
    }
}

/// Adds a task, or rewrites the one of that id while it hasn't started: a field left out stays as it is. Either way it
/// waits for the user's OK. `repoId` is the project it is in, when that isn't the tree's, and `lands` whether the user
/// sees a draft first.
public struct TreePut: RPCMethod {
    public static let name = "tree.put"
    public typealias Result = TaskTree
    public var id: String, task: String
    public var title: String?, words: String?, done: String?, needs: [String]?, agent: String?, repoId: String?
    public var lands: TreeTask.Landing?
    public init(
        id: String, task: String, title: String? = nil, words: String? = nil, done: String? = nil,
        needs: [String]? = nil, agent: String? = nil, repoId: String? = nil, lands: TreeTask.Landing? = nil
    ) {
        (self.id, self.task, self.title, self.words) = (id, task, title, words)
        (self.done, self.needs, self.agent, self.repoId, self.lands) = (done, needs, agent, repoId, lands)
    }
}

/// Takes a task out. What needed it no longer waits for it, and its chat stays.
public struct TreeDrop: RPCMethod {
    public static let name = "tree.drop"
    public typealias Result = TaskTree
    public var id: String, task: String
    public init(id: String, task: String) { (self.id, self.task) = (id, task) }
}

/// Asks the user something only they know. The tasks it `holds` wait for the answer.
public struct TreeAsk: RPCMethod {
    public static let name = "tree.ask"
    public typealias Result = TaskTree
    public var id: String, text: String, choices: [String], holds: [String]
    public init(id: String, text: String, choices: [String] = [], holds: [String] = []) {
        (self.id, self.text, self.choices, self.holds) = (id, text, choices, holds)
    }
}

/// Says in a line or two what the user has now (`TaskTree.told`).
public struct TreeTell: RPCMethod {
    public static let name = "tree.tell"
    public typealias Result = TaskTree
    public var id: String, words: String
    public init(id: String, words: String) { (self.id, self.words) = (id, words) }
}

/// How many of the tasks' agents work on this Mac, and on each server that has some, and how many may at once. Sent to
/// whoever watches `agentPlaces`.
public struct AgentPlacesEvent: RPCEvent, Equatable {
    public static let name = "event.agentPlaces"
    public var places: [AgentPlaces]
    public init(places: [AgentPlaces]) { self.places = places }
}

/// Says how the work of a task that hasn't started will land (`TreeTask.lands`): the user's pick beside it.
public struct TreeLand: RPCMethod {
    public static let name = "tree.land"
    public typealias Result = TaskTree
    public var id: String, task: String, lands: TreeTask.Landing
    public init(id: String, task: String, lands: TreeTask.Landing) {
        (self.id, self.task, self.lands) = (id, task, lands)
    }
}

/// Shows the user the draft of the task that `session` works on. Kelp keeps copies of its pictures and its page.
public struct TreeShow: RPCMethod {
    public static let name = "tree.show"
    public typealias Result = TaskTree
    public var session: String, draft: TreeDraft
    public init(session: String, draft: TreeDraft) { (self.session, self.draft) = (session, draft) }
}

/// Has a task's agent draw it again, with what the user wants to be different.
public struct TreeRevise: RPCMethod {
    public static let name = "tree.revise"
    public typealias Result = TaskTree
    public var id: String, task: String, words: String
    public init(id: String, task: String, words: String) { (self.id, self.task, self.words) = (id, task, words) }
}

/// The user's OK for draft `draft` of a task: its agent builds that, with the `option` picked and the `parts` that are
/// on. Refused when there is a newer draft.
public struct TreeApprove: RPCMethod {
    public static let name = "tree.approve"
    public typealias Result = TaskTree
    public var id: String, task: String, draft: Int, option: String?, parts: [String]
    public init(id: String, task: String, draft: Int, option: String? = nil, parts: [String] = []) {
        (self.id, self.task, self.draft, self.option, self.parts) = (id, task, draft, option, parts)
    }
}

/// Shows how the work of the task that `session` does looks, before and after. Kelp keeps copies of the files, and the
/// ones from an earlier call go.
public struct TreeProve: RPCMethod {
    public static let name = "tree.prove"
    public typealias Result = TaskTree
    public var session: String, proof: TreeProof
    public init(session: String, proof: TreeProof) { (self.session, self.proof) = (session, proof) }
}

/// Everything there is to judge a task's pull request by, as text: what was asked for, the draft the user said OK to,
/// the pull request's own words, and what it changes as of the commit the manager was asked about. A large change comes
/// in parts, and the text names the next one.
public struct TreeReview: RPCMethod {
    public static let name = "tree.review"
    public typealias Result = String
    public var id: String, task: String, part: Int?
    public init(id: String, task: String, part: Int? = nil) { (self.id, self.task, self.part) = (id, task, part) }
}

/// The manager's word on a task's pull request as of `commit`: `right`, and Kelp merges it, or `words` go to its agent
/// as what has to change.
public struct TreeJudge: RPCMethod {
    public static let name = "tree.judge"
    public typealias Result = TaskTree
    public var id: String, task: String, commit: String, right: Bool, words: String
    public init(id: String, task: String, commit: String, right: Bool, words: String) {
        (self.id, self.task, self.commit, self.right, self.words) = (id, task, commit, right, words)
    }
}

/// Puts the work of the task that `session` does into the project's base branch, for a task that lands there by itself
/// (`TreeTask.Landing.main`). Each call takes in what the base got since and names the commit to test. The call that
/// says this one was `tested` pushes it.
public struct TreeMain: RPCMethod {
    public static let name = "tree.main"
    public static var timeout: TimeInterval? { 900 }   // a push runs the project's own hooks
    public struct Result: Codable, Sendable, Equatable {
        /// The base branch, and the commit that is in it (`isIn`) or is to be tested. It is nil when `conflicts` has
        /// the files that both changed, for the chat to resolve.
        public var base: String, commit: String?, isIn: Bool, conflicts: [String]
        public init(base: String, commit: String? = nil, isIn: Bool = false, conflicts: [String] = []) {
            (self.base, self.commit, self.isIn, self.conflicts) = (base, commit, isIn, conflicts)
        }
    }
    public var session: String, tested: String?
    public init(session: String, tested: String? = nil) { (self.session, self.tested) = (session, tested) }
}
