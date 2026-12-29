import Agents
import Core
import Foundation
import GRDB

extension Trees {
    convenience init(_ forges: Forges, _ sessions: Sessions, _ workspaces: Workspaces) {
        let root = sessions.root
        self.init(
            forges,
            Hands(
                live: sessions.live,
                start: { [weak sessions, weak workspaces] repo, tree, task in
                    guard let sessions, let workspaces else { throw RPCError.updating }
                    let agent = task.agent ?? sessions.settings[SettingKeys.defaultAgent]
                    guard Session.isAgent(agent) else { throw RPCError.invalidParams("“\(agent)” is no agent.") }
                    let manifest = try sessions.setup.manifest(agent, command: nil)
                    let made = try workspaces.createBranchWorkspace(
                        in: repo, WorktreeCreate(repoId: repo.id, note: task.title, tabs: false))
                    var launch = Sessions.Launch()
                    (launch.title, launch.prompt) = (task.title, tree.prompt(for: task))
                    return try sessions.spawn(
                        cwd: made.worktree.path, manifest: manifest, worktreeId: made.worktree.id, launch)
                },
                ask: { [weak sessions] words in
                    guard let sessions else { throw RPCError.updating }
                    _ = try OverviewSend(text: words).handle(sessions)
                },
                wake: { [weak sessions] words in
                    guard let sessions, sessions.settings[SettingKeys.overviewTalk] != "off" else { return }
                    _ = try OverviewChat(root: root).remind(words, sessions)
                }))
    }
}

extension TaskTree: FetchableRecord, PersistableRecord { public static let databaseTableName = "taskTree" }

extension Store {
    /// The trees, the newest first, without those over for two weeks.
    func trees(repo: String? = nil, now: Date = Date()) throws -> [TaskTree] {
        try db.read { try TaskTree.order(Column("made").desc).fetchAll($0) }.filter {
            (repo == nil || $0.repoId == repo) && (!$0.state.isOver || $0.made > now.addingTimeInterval(-14 * 86400))
        }
    }
    func tree(_ id: String) throws -> TaskTree? { try db.read { try TaskTree.fetchOne($0, key: id) } }

    @discardableResult
    func change(tree id: String, _ edit: (inout TaskTree) throws -> Void) throws -> TaskTree {
        guard let tree = try update(TaskTree.self, id, edit) else {
            throw RPCError.invalidParams("There is no task tree \(id.prefix(8)).")
        }
        return tree
    }
}

extension TreeList: Handled {
    static let agents = AgentAccess.reads
    static var quick: Bool { true }
    func handle(_ store: Store) throws -> [TaskTree] { try store.trees(repo: repoId) }
}

extension TreeNew: Handled {
    static let theUsers = "That is the user's: in Kelp's window, or `kelp tree` in a terminal of theirs."
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        let trees = follows.trees
        guard !words.allSatisfy(\.isWhitespace) else { throw RPCError.invalidParams("Say what you want done.") }
        guard let repo = try trees.store.repo(repoId) else { throw RPCError.noProject(repoId) }
        let tree = try trees.store.save(TaskTree(repoId: repo.id, words: words))
        do {
            try trees.hands.ask(
                "\(words)\n\nThis is a goal for a task tree: \(tree.id.prefix(8)), in the project \(repo.name).")
        } catch {   // nobody would make its tasks
            Log.store.attempt("forgetting the tree \(tree.id)") { try trees.store.delete(tree) }
            throw error
        }
        return tree
    }
}

extension TreeAllow: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { try $0.allow(seen: revision) }
    }
}

extension TreeTurn: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { tree in
            guard !tree.state.isOver else { throw RPCError.refused("That goal is over: begin a new one.") }
            let started = tree.state != .draft
            guard state == .stopped || started && [.running, .paused].contains(state) else {
                throw RPCError.invalidParams("A tree can be stopped, and once you said OK held or let go on.")
            }
            tree.state = state
        }
    }
}

extension TreeAnswer: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        let tree = try follows.trees.change(id) { try $0.answer(question, words) }
        let asked = tree.questions.first { $0.id == question }?.text ?? ""
        follows.trees.tell("The user answered “\(asked)”: \(words)", of: tree)
        return tree
    }
}

extension TreePut: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { tree in
            guard tree[task] == nil else {
                return try tree.change(task) { now in
                    (now.title, now.words) = (title ?? now.title, words ?? now.words)
                    (now.done, now.needs) = (done ?? now.done, needs ?? now.needs)
                    now.agent = agent ?? now.agent
                }
            }
            try tree.add(
                .init(
                    id: task, title: title ?? "", words: words ?? "", done: done ?? "", needs: needs ?? [],
                    agent: agent))
        }
    }
}

extension TreeDrop: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { try $0.drop(task) }
    }
}

extension TreeAsk: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { try $0.ask(text, choices: choices, holds: holds) }
    }
}

extension TreeTell: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { $0.told = words }
    }
}

extension Methods {
    static let treeMethods: [any Answered.Type] = [
        TreeList.self, TreeNew.self, TreeAllow.self, TreeTurn.self, TreeAnswer.self, TreePut.self, TreeDrop.self,
        TreeAsk.self, TreeTell.self
    ]
}
