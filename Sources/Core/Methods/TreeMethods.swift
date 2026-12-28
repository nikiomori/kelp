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

/// Begins a tree for what the user wants, and gives it to Agents Overview's agent to split into tasks.
public struct TreeNew: RPCMethod {
    public static let name = "tree.new"
    public typealias Result = TaskTree
    public var repoId: String, words: String
    public init(repoId: String, words: String) { (self.repoId, self.words) = (repoId, words) }
}

/// The user's OK for the tasks of a tree as they were at `revision` (`TaskTree.revision`): from now on they start by
/// themselves. Refused when the tasks have changed since.
public struct TreeAllow: RPCMethod {
    public static let name = "tree.allow"
    public typealias Result = TaskTree
    public var id: String, revision: Int
    public init(id: String, revision: Int) { (self.id, self.revision) = (id, revision) }
}

/// Holds a tree (`paused`), lets it go on (`running`) or ends it (`stopped`). A task at work goes on in its chat.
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
    public var id: String, question: Int, words: String
    public init(id: String, question: Int, words: String) {
        (self.id, self.question, self.words) = (id, question, words)
    }
}

/// Adds a task, or rewrites the one of that id while it hasn't started: a field left out stays as it is. Either way it
/// waits for the user's OK.
public struct TreePut: RPCMethod {
    public static let name = "tree.put"
    public typealias Result = TaskTree
    public var id: String, task: String
    public var title: String?, words: String?, done: String?, needs: [String]?, agent: String?
    public init(
        id: String, task: String, title: String? = nil, words: String? = nil, done: String? = nil,
        needs: [String]? = nil, agent: String? = nil
    ) {
        (self.id, self.task, self.title, self.words) = (id, task, title, words)
        (self.done, self.needs, self.agent) = (done, needs, agent)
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
