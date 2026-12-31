import Agents
import Core
import Foundation
import GRDB

extension Trees {
    /// What it needs of the sessions and the workspaces.
    struct Hands: Sendable {
        let live: SessionTable
        /// Starts an agent on the task in a branch of its own.
        let start: @Sendable (Repo, TaskTree, TreeTask) throws -> Session
        /// Gives Agents Overview's agent what the user wants, as their own message.
        let ask: @Sendable (String) throws -> Void
        /// Gives Agents Overview's agent news to read, as it is given another agent's report.
        let wake: @Sendable (String) throws -> Void
        /// Gives a task's agent something to do, once it is at its prompt (`Sessions.hand`).
        var hand: @Sendable (String, _ chat: String) -> Void = { _, _ in }
        /// Attaches again to a chat on a server whose connection dropped (`Sessions.wake`).
        var attach: @Sendable (String) throws -> Void = { _ in }
        /// What the user said about a project (`ProjectPages.told`).
        var told: @Sendable (Repo) -> [String] = { _ in [] }
        /// The pictures the user showed Agents Overview's agent with what they wish now (`ShownPictures`).
        var shown: @Sendable () -> [String] = { [] }
        /// Where Kelp keeps the drafts' files.
        var drafts = FileManager.default.temporaryDirectory.appendingPathComponent("drafts")
        /// Changes a chat's record, running or not (`Sessions.edit`).
        var edit: @Sendable (String, @escaping @Sendable (inout Session) -> Void) throws -> Void = { _, _ in }
        /// Puts a merged task's workspace away unless it has to stay (`Workspaces.tidyBranch`), then does the rest.
        var close: @Sendable (String, GitHub.PullRequest?, @escaping @Sendable () -> Void) -> Void = { _, _, _ in }
        /// Whether the manager looks at the pull requests and has them merged.
        var merges: @Sendable () -> Bool = { false }
        /// The most agents at once on this Mac (nil: no limit), and whether it has all the work it gets through.
        var mac: @Sendable () -> (most: Int?, isBusy: Bool) = { (nil, false) }
    }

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
                    let onHost = repo.host(sessions.remotes) != nil
                    let prompt = tree.prompt(for: task, told: ProjectPages(root: root).told(repo), onHost: onHost)
                    launch.title = task.title
                    launch.prompt = Trees.showing(tree.pictures(for: task), prompt, onHost: onHost)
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
                },
                hand: { [weak sessions] in sessions?.hand($0, to: $1) },
                attach: { [weak sessions] in _ = try sessions?.liveSession($0) },
                told: { ProjectPages(root: root).told($0) },
                shown: { [weak sessions] in
                    guard let sessions,
                        let chat = sessions.store.look("Agents Overview's chat", { try $0.overviewSession() }) ?? nil
                    else { return [] }
                    return sessions.live[chat.id]?.state.withLock { $0.kept.shownPictures.take() } ?? []
                },
                drafts: Paths.drafts(in: root),
                edit: { [weak sessions] in try sessions?.edit($0, $1) },
                close: { [weak workspaces] id, pr, then in
                    workspaces?.headQueue.async { [weak workspaces] in
                        workspaces?.tidyBranch(id, merged: pr, finished: true)
                        then()
                    }
                },
                merges: { [weak sessions] in
                    guard let settings = sessions?.settings else { return false }
                    return settings[SettingKeys.overviewMerges] && settings[SettingKeys.overviewTalk] != "off"
                },
                mac: { [weak sessions] in
                    guard sessions?.settings[SettingKeys.overviewLoad] == true else { return (nil, false) }
                    let cores = ProcessInfo.processInfo.activeProcessorCount
                    return (AgentPlaces.most(cores: cores), ThisMacLoad.isBusy)
                }))
    }
}

extension TaskTree: FetchableRecord, PersistableRecord { public static let databaseTableName = "taskTree" }

extension Store {
    /// The trees, the newest first, without those that ended two weeks ago.
    func trees(repo: String? = nil, now: Date = Date()) throws -> [TaskTree] {
        let old = now.addingTimeInterval(-14 * 86400)
        return try db.read { try TaskTree.order(Column("made").desc).fetchAll($0) }.filter {
            (repo.map($0.projects.contains) ?? true) && (!$0.state.isOver || $0.changed ?? $0.made > old)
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
        var tree = try trees.store.save(TaskTree(repoId: repo.id, words: words))
        let more = after.map { " It goes on from the tree \($0.prefix(8)), which is over." } ?? ""
        let about = "This is a goal for a task tree: \(tree.id.prefix(8)), in the project \(repo.name).\(more)"
        do {
            if files != nil { tree = try trees.keeping(files, in: tree.id) { $0.files = $1 }.tree }
            try trees.hands.ask(Trees.first(tree.files, "\(words)\n\n\(about)"))
        } catch {   // nobody would make its tasks
            trees.forget(tree.files)
            Log.store.attempt("forgetting the tree \(tree.id)") { try trees.store.delete(tree) }
            trees.told()
            throw error
        }
        trees.told()
        return tree
    }
}

extension TreeBegin: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree {
        let trees = follows.trees
        guard !words.allSatisfy(\.isWhitespace) else { throw RPCError.invalidParams("Give the user's words.") }
        guard let repo = try trees.store.repo(repoId) else { throw RPCError.noProject(repoId) }
        // Its agent may have written down the pictures' paths, which are no words of the user's.
        let theirs = SentPictures(words).words, title = try TreeName.line(title)
        var tree = TaskTree(repoId: repo.id, words: theirs.isEmpty ? title : theirs)
        tree.title = title
        defer { trees.told() }
        tree = try trees.store.save(tree)
        return try trees.keepShown(in: tree)
    }
}

extension TreeSay: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        let trees = follows.trees
        guard let tree = try trees.store.tree(id), !tree.state.isOver else {
            throw RPCError.refused("That goal is over: begin a new one.")
        }
        if let task { return try say(about: task, trees) }
        // The tasks it is about get them as they get those of the goal's own words.
        let kept = try trees.keeping(files, in: id) { $0.files = ($0.files ?? []) + ($1 ?? []) }.kept
        let isBare = words.allSatisfy(\.isWhitespace) && kept == nil
        let words = isBare ? "Plan again what hasn't started." : Trees.said(words, kept)
        do {
            // Without its name: the agent gave it that, and here it would read as the user's own words.
            try trees.hands.ask(Trees.first(kept, "\(words)\n\nThis is about the task tree \(tree.id.prefix(8))."))
        } catch {
            if kept != nil { _ = try trees.change(id) { $0.files = tree.files } }
            trees.forget(kept)
            throw error
        }
        return try trees.change(id) { $0.asked = Date() }
    }
}

extension TreeName: Handled {
    /// A name as a line that fits a row, whatever the agent gave it.
    static func line(_ title: String) throws -> String {
        let line = title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)
        guard !line.isEmpty else { throw RPCError.invalidParams("A tree needs its name.") }
        return String(line)
    }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        let line = try Self.line(title)
        return try follows.trees.change(id) { $0.title = line }
    }
}

extension TreeAllow: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        let answers = answers ?? [:]
        let tree = try follows.trees.change(id) {
            try $0.allow(seen: revision, without: without ?? [], answers: answers)
        }
        for question in answers.keys.sorted() { follows.trees.tellAnswer(question, of: tree) }
        return tree
    }
}

extension TreeTurn: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { tree in
            guard !tree.state.isOver else { throw RPCError.refused("That goal is over: begin a new one.") }
            if state == .later { return try tree.putOff() }
            let started = ![.draft, .later].contains(tree.state)
            guard state == .stopped || started && [.running, .paused].contains(state) else {
                throw RPCError.invalidParams("A tree can be stopped, and once you said OK held or let go on.")
            }
            tree.state = state
            if state == .stopped { tree.changed = Date() }
        }
    }
}

extension TreeAnswer: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.connect(question, words, in: id)
        let tree = try follows.trees.keeping(files, in: id) { try $0.answer(question, words, $1) }.tree
        follows.trees.tellAnswer(question, of: tree)
        return tree
    }
}

extension TreePut: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree {
        if let repoId, try follows.trees.store.repo(repoId) == nil { throw RPCError.noProject(repoId) }
        return try follows.trees.change(id) { tree in
            guard tree[task] == nil else {
                return try tree.change(task) { now in
                    (now.title, now.words) = (title ?? now.title, words ?? now.words)
                    (now.done, now.needs) = (done ?? now.done, needs ?? now.needs)
                    (now.agent, now.repoId) = (agent ?? now.agent, repoId ?? now.repoId)
                    now.lands = lands ?? now.lands
                }
            }
            var new = TreeTask(
                id: task, title: title ?? "", words: words ?? "", done: done ?? "", needs: needs ?? [],
                agent: agent, repoId: repoId)
            new.lands = lands
            try tree.add(new)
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
        TreeAsk.self, TreeTell.self, TreeSay.self, TreeName.self, TreeBegin.self, SessionKeep.self,
        TreeLand.self, TreeShow.self, TreeRevise.self, TreeApprove.self, TreeMain.self, TreeReview.self,
        TreeJudge.self, TreeProve.self
    ]
}
