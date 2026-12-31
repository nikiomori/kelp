import Core
import Foundation

/// Drafts of tasks (`TreeDraft`): the agent shows one, the user says OK or what should be different, and the manager
/// passes that on.
extension Trees {
    static let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]

    /// Makes a place for files an agent shows, which are gone from where it made them once its workspace is, and
    /// returns what copies one there. Those of goals that no list has any more go.
    func keeper(of tree: TaskTree) throws -> (_ path: String, _ name: String, _ kinds: Set<String>) throws ->
        String
    {
        let files = FileManager.default, listed = Set(try store.trees().map(\.id))
        try files.createDirectory(at: hands.drafts, withIntermediateDirectories: true)
        for old in try files.contentsOfDirectory(atPath: hands.drafts.path) where !listed.contains(old) {
            Log.store.attempt("forgetting the drafts of \(old)") {
                try files.removeItem(at: hands.drafts.appendingPathComponent(old))
            }
        }
        let folder = hands.drafts.appendingPathComponent(tree.id).appendingPathComponent(UUID().uuidString)
        return { path, name, kinds in
            let kind = URL(fileURLWithPath: path).pathExtension.lowercased()
            guard kinds.contains(kind), let data = Artifacts.small(path, limit: 16 << 20) else {
                throw RPCError.invalidParams(
                    "\(path) is no file Kelp can show: \(kinds.sorted().joined(separator: ", ")), up to 16 MB.")
            }
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let to = folder.appendingPathComponent(name).appendingPathExtension(kind)
            try data.write(to: to)
            return to.path
        }
    }

    fileprivate func keep(_ draft: TreeDraft, in tree: TaskTree) throws -> TreeDraft {
        let kept = try keeper(of: tree)
        var draft = draft
        for (list, name) in [(\TreeDraft.options, "option"), (\.views, "view")] {
            for at in draft[keyPath: list].indices {
                draft[keyPath: list][at].picture = try draft[keyPath: list][at].picture.map {
                    try kept($0, "\(name)-\(at + 1)", Self.pictures)
                }
            }
        }
        draft.page = try draft.page.map { try kept($0, "page", ["html", "htm", "md", "pdf", "png", "svg", "txt"]) }
        return draft
    }

    fileprivate func keep(_ proof: TreeProof, in tree: TaskTree) throws -> TreeProof {
        let kept = try keeper(of: tree)
        return TreeProof(
            before: try proof.before.map { try kept($0, "before", Self.pictures) },
            after: try proof.after.map { try kept($0, "after", Self.pictures) },
            video: try proof.video.map { try kept($0, "video", ["mp4", "mov", "m4v"]) })
    }

    /// The task that chat `session` works on, and its goal.
    func task(of session: String) throws -> (tree: TaskTree, task: TreeTask)? {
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
        let kept = try trees.keep(draft, in: tree)
        return try trees.change(tree.id) { try $0.show(kept, of: task.id) }
    }
}

extension TreeProve: Handled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(reportsFor: session) }
    func handle(_ follows: PRFollows) throws -> TaskTree { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> TaskTree {
        guard let (tree, task) = try trees.task(of: session) else {
            throw RPCError.refused("This chat works on no task of a goal.")
        }
        guard proof.before != nil || proof.after != nil || proof.video != nil else {
            throw RPCError.invalidParams("Give a picture or a video.")
        }
        let kept = try trees.keep(proof, in: tree)
        return try trees.change(tree.id) { $0.move(task.id) { $0.proof = kept } }
    }
}

extension TreeSay {
    /// Gives the manager what the user said about a task's draft.
    func say(about task: String, _ trees: Trees) throws -> TaskTree {
        guard !words.allSatisfy(\.isWhitespace) || files?.isEmpty == false else {
            throw RPCError.invalidParams("Say what should be different.")
        }
        var number = 0
        let (tree, kept) = try trees.keeping(files, in: id) { number = try $0.say(words, $1, aboutDraftOf: task) }
        do {
            let about = "This is about draft \(number) of “\(task)”, a task of the tree \(id.prefix(8))."
            try trees.hands.ask(Trees.first(kept, "\(Trees.said(words, kept))\n\n\(about)"))
            return tree
        } catch {   // it never got there, so the draft still waits
            Log.store.attempt("taking back what was said of \(task)") {
                _ = try trees.change(id) { $0.move(task) { _ = $0.talk?.popLast() } }
            }
            trees.forget(kept)
            throw error
        }
    }
}

/// Agents Overview's agent asks for it, in a turn of the user's (`OverviewRules.begins`), and no other agent.
extension TreeRevise: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> TaskTree {
        var told = words
        if let tree = try trees.store.tree(id), let now = tree[task] {
            let new = (now.talk ?? []).filter { $0.draft == now.draft?.number }.flatMap { $0.files ?? [] }
            told = Trees.showing(new, now.redraw(words), onHost: trees.host(of: now, in: tree) != nil)
        }
        return try trees.give(told, to: task, in: id) { try $0.revise(task, words) }
    }
}

extension TreeApprove: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> TaskTree { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> TaskTree {
        var trial = try trees.store.tree(id) ?? TaskTree(repoId: "", words: "")
        try trial.approve(task, draft: draft, option: option, parts: parts)
        guard let built = trial[task], let ok = built.approved else { return trial }
        let onHost = trees.host(of: built, in: trial) != nil
        return try trees.give("\(built.built(ok, onHost: onHost)) \(TreeTask.opens)", to: task, in: id) {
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
        let there = try store.tree(id)?[task]?.chat.flatMap(chat).flatMap {
            $0.status == .exited && !$0.connectionLost ? nil : $0.id
        }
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
