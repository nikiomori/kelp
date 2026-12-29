import Foundation

/// What may change in a tree, whoever asks. Each refusal says what to do instead, because an agent reads it.
extension TaskTree {
    public mutating func add(_ task: TreeTask) throws {
        try open()
        guard self[task.id] == nil else { throw RPCError.refused("There is a task “\(task.id)” already.") }
        guard tasks.count(where: { $0.state != .dropped }) < Self.most else {
            throw RPCError.refused("A tree holds \(Self.most) tasks. Tell the user what is left over.")
        }
        var task = task
        (task.state, task.allowed) = (.planned, false)
        try check(task)
        tasks.append(task)
        revision += 1
    }

    /// Rewrites a task that hasn't started, or begins one that is stuck anew. It needs the user's OK again, because it
    /// isn't what they saw.
    public mutating func change(_ id: String, _ edit: (inout TreeTask) -> Void) throws {
        try open()
        let at = try index(id)
        guard [.planned, .stuck].contains(tasks[at].state) else {
            throw RPCError.refused(
                "“\(id)” is \(tasks[at].state.rawValue), so it can't be changed: take it out instead.")
        }
        var task = tasks[at]
        edit(&task)
        guard task != tasks[at] else { return }
        try check(task)
        (task.state, task.allowed) = (.planned, false)
        (task.worktreeId, task.chat, task.number, task.note) = (nil, nil, nil, nil)
        tasks[at] = task
        revision += 1
    }

    /// Takes a task out. What needed it no longer waits for it.
    public mutating func drop(_ id: String) throws {
        try open()
        let at = try index(id)
        guard tasks[at].state != .merged else { throw RPCError.refused("“\(id)” is merged already.") }
        tasks[at].state = .dropped
        revision += 1
        settle()
    }

    public mutating func ask(_ text: String, choices: [String], holds: [String]) throws {
        try open()
        for id in holds { _ = try index(id) }
        questions.append(.init(id: (questions.map(\.id).max() ?? 0) + 1, text: text, choices: choices, holds: holds))
        revision += 1
    }

    public mutating func answer(_ question: Int, _ words: String) throws {
        guard let at = questions.firstIndex(where: { $0.id == question }) else {
            throw RPCError.invalidParams("There is no question \(question).")
        }
        guard questions[at].answer == nil else { throw RPCError.refused("That question is answered already.") }
        questions[at].answer = words
        revision += 1
    }

    /// The user's OK for every task there is, as they saw them at `revision`.
    public mutating func allow(seen: Int) throws {
        try open()
        guard seen == revision else {
            throw RPCError.refused("The tasks have changed since you looked. Look at them again.")
        }
        guard tasks.contains(where: { !$0.state.isOver }) else {
            throw RPCError.refused("There is no task to start yet.")
        }
        for at in tasks.indices { tasks[at].allowed = true }
        state = .running
    }

    /// Records where a task got to, and ends the tree with its last one.
    public mutating func move(_ id: String, _ edit: (inout TreeTask) -> Void) {
        guard let at = tasks.firstIndex(where: { $0.id == id }) else { return }
        edit(&tasks[at])
        settle()
    }

    private mutating func settle() {
        guard state == .running, tasks.contains(where: { $0.state == .merged }), tasks.allSatisfy(\.state.isOver) else {
            return
        }
        state = .done
    }

    private func open() throws {
        guard !state.isOver else { throw RPCError.refused("That goal is over: begin a new one.") }
    }
    private func index(_ id: String) throws -> Int {
        guard let at = tasks.firstIndex(where: { $0.id == id }) else {
            throw RPCError.invalidParams("There is no task “\(id)”.")
        }
        return at
    }

    /// Refuses a task its agent couldn't work from, and one that would wait for itself.
    private func check(_ task: TreeTask) throws {
        for (name, words) in [("id", task.id), ("title", task.title), ("words", task.words), ("done", task.done)]
        where words.allSatisfy(\.isWhitespace) {
            throw RPCError.invalidParams("A task needs its \(name).")
        }
        var after = task.needs, seen: Set<String> = []
        while let id = after.popLast() {
            guard id != task.id else { throw RPCError.invalidParams("“\(task.id)” would wait for itself.") }
            if seen.insert(id).inserted { after += try tasks[index(id)].needs }
        }
    }
}
