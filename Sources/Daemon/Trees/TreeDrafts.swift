import Core
import Foundation

/// Drafts of tasks (`TreeDraft`): the agent shows one, the user says OK or what should be different, and the manager
/// passes that on.
extension Trees {
    /// Keeps the files of a draft, which are gone from where the agent made them once its workspace is. Those of goals
    /// that no list has any more go.
    fileprivate func keep(_ draft: TreeDraft, of task: TreeTask, in tree: TaskTree) throws -> TreeDraft {
        let files = FileManager.default, listed = Set(try store.trees().map(\.id))
        try files.createDirectory(at: hands.drafts, withIntermediateDirectories: true)
        for old in try files.contentsOfDirectory(atPath: hands.drafts.path) where !listed.contains(old) {
            Log.store.attempt("forgetting the drafts of \(old)") {
                try files.removeItem(at: hands.drafts.appendingPathComponent(old))
            }
        }
        let folder = hands.drafts.appendingPathComponent(tree.id).appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        func kept(_ path: String, as name: String, _ kinds: Set<String>) throws -> String {
            let kind = URL(fileURLWithPath: path).pathExtension.lowercased()
            guard kinds.contains(kind), let data = Artifacts.small(path, limit: 16 << 20) else {
                throw RPCError.invalidParams(
                    "\(path) is no file Kelp can show: \(kinds.sorted().joined(separator: ", ")), up to 16 MB.")
            }
            let to = folder.appendingPathComponent(name).appendingPathExtension(kind)
            try data.write(to: to)
            return to.path
        }
        var draft = draft
        let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]
        for (list, name) in [(\TreeDraft.options, "option"), (\.views, "view")] {
            for at in draft[keyPath: list].indices {
                draft[keyPath: list][at].picture = try draft[keyPath: list][at].picture.map {
                    try kept($0, as: "\(name)-\(at + 1)", pictures)
                }
            }
        }
        draft.page = try draft.page.map { try kept($0, as: "page", ["html", "htm", "md", "pdf", "png", "svg", "txt"]) }
        return draft
    }

    /// The task that chat `session` works on, and its goal.
    fileprivate func task(of session: String) throws -> (tree: TaskTree, task: TreeTask)? {
        for tree in try store.trees() where !tree.state.isOver {
            for task in tree.tasks where task.chat.flatMap(chat)?.id == session { return (tree, task) }
        }
        return nil
    }
}

extension TreeShow: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: session) }
    func handle(_ follows: PRFollows) throws -> TaskTree { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> TaskTree {
        guard let (tree, task) = try trees.task(of: session) else {
            throw RPCError.refused("This chat works on no task of a goal.")
        }
        var trial = tree
        try trial.show(draft, of: task.id)   // nothing is copied for a draft that is refused
        let kept = try trees.keep(draft, of: task, in: tree)
        return try trees.change(tree.id) { try $0.show(kept, of: task.id) }
    }
}

extension TreeSay {
    /// Gives the manager what the user said about a task's draft.
    func say(about task: String, _ trees: Trees) throws -> TaskTree {
        guard !words.allSatisfy(\.isWhitespace) else {
            throw RPCError.invalidParams("Say what should be different.")
        }
        var number = 0
        let tree = try trees.change(id) { number = try $0.say(words, aboutDraftOf: task) }
        do {
            try trees.hands.ask(
                "\(words)\n\nThis is about draft \(number) of “\(task)”, a task of the tree \(id.prefix(8)).")
            return tree
        } catch {   // it never got there, so the draft still waits
            Log.store.attempt("taking back what was said of \(task)") {
                _ = try trees.change(id) { $0.move(task) { _ = $0.talk?.popLast() } }
            }
            throw error
        }
    }
}

/// Agents Overview's agent asks for it, in a turn of the user's (`OverviewRules.begins`), and no other agent.
extension TreeRevise: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> TaskTree {
        try trees.give(
            "Change the draft before anything is built: \(words)\n\nThen show it with `kelp tree draft` as before, its "
                + "first line saying what is different, and end your turn.", to: task, in: id
        ) { try $0.revise(task, words) }
    }
}

extension TreeApprove: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> TaskTree {
        var trial = try trees.store.tree(id) ?? TaskTree(repoId: "", words: "")
        try trial.approve(task, draft: draft, option: option, parts: parts)
        guard let built = trial[task], let ok = built.approved else { return trial }
        return try trees.give("\(built.built(ok)) \(TreeTask.opens)", to: task, in: id) {
            try $0.approve(task, draft: draft, option: option, parts: parts)
        }
    }
}

extension Trees {
    /// Changes a task whose draft was answered, and gives its agent `words`. When its chat is gone the task starts anew
    /// in another, which is told all there is to know (`TaskTree.prompt`).
    fileprivate func give(
        _ words: String, to task: String, in id: String, _ edit: (inout TaskTree) throws -> Void
    ) throws -> TaskTree {
        let there = try store.tree(id)?[task]?.chat.flatMap(chat).flatMap { $0.status == .exited ? nil : $0.id }
        let tree = try change(id) { tree in
            try edit(&tree)
            guard there == nil else { return }
            tree.move(task) { ($0.state, $0.chat, $0.worktreeId, $0.handed) = (.planned, nil, nil, nil) }
        }
        if let there { hands.hand(words, there) }
        return tree
    }
}

extension TreeLand: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree {
        try follows.trees.change(id) { try $0.land(task, lands) }
    }
}
