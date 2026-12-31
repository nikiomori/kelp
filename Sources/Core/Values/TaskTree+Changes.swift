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
        (task.drafts, task.talk, task.approved, task.handed, task.landed) = (nil, nil, nil, nil, nil)
        (task.built, task.proof, task.check) = (nil, nil, nil)
        tasks[at] = task
        revision += 1
    }

    /// Takes a task out. What needed it no longer waits for it, and needs the user's OK again: it would build on
    /// something else than what they saw.
    public mutating func drop(_ id: String) throws {
        try open()
        let at = try index(id)
        guard tasks[at].state != .merged else { throw RPCError.refused("“\(id)” is merged already.") }
        tasks[at].state = .dropped
        for other in tasks.indices where tasks[other].state == .planned && tasks[other].needs.contains(id) {
            tasks[other].allowed = false
        }
        revision += 1
        settle()
    }

    public mutating func ask(_ text: String, choices: [String], holds: [String]) throws {
        try open()
        for id in holds { _ = try index(id) }
        questions.append(.init(id: (questions.map(\.id).max() ?? 0) + 1, text: text, choices: choices, holds: holds))
        revision += 1
    }

    /// What the user is asked before Kelp connects to a server, and the two answers.
    public static let (connect, notNow) = ("Connect", "Not Now")
    /// Has the tasks `held` wait until the user lets Kelp connect to `host`. One question does for all of them.
    public mutating func askToConnect(_ host: String, for held: [String]) throws {
        if let at = questions.firstIndex(where: { $0.connects == host && $0.answer == nil }) {
            questions[at].holds += held.filter { !questions[at].holds.contains($0) }
        } else {
            try ask("Connect to \(host)?", choices: [Self.connect, Self.notNow], holds: held)
            questions[questions.count - 1].connects = host
        }
    }
    /// Takes the question back once the server is connected some other way.
    public mutating func connected(_ host: String) {
        questions.removeAll { $0.connects == host && $0.answer == nil }
    }

    /// The user's answer, with the pictures they put with it. About a task whose draft waits, it is also what they say
    /// of that draft.
    public mutating func answer(_ question: Int, _ words: String, _ files: [String]? = nil) throws {
        guard let at = questions.firstIndex(where: { $0.id == question }) else {
            throw RPCError.invalidParams("There is no question \(question).")
        }
        guard questions[at].answer == nil else { throw RPCError.refused("That question is answered already.") }
        (questions[at].answer, questions[at].files) = (words, files)
        revision += 1
        if questions[at].connects == nil, !state.isOver {
            for id in questions[at].holds where self[id]?.state == .drafted {
                _ = try say(words, files, aboutDraftOf: id)
            }
        }
        // Not connecting puts what is for there back to what the user hasn't said OK to, or it would ask at once again.
        if questions[at].connects != nil, words != Self.connect {
            for id in questions[at].holds { move(id) { $0.allowed = false } }
        }
        // Asked before there was a task to do, it is what the agent makes the plan from now.
        if tasks.allSatisfy({ $0.state == .dropped }) { asked = Date() }
    }

    /// The user's OK for every task there is, as they saw them at `revision`, but for those in `without`, which go. A
    /// tree the user holds stays held.
    public mutating func allow(seen: Int, without: [String] = [], answers: [Int: String] = [:]) throws {
        try open()
        guard seen == revision else {
            throw RPCError.refused("The tasks have changed since you looked. Look at them again.")
        }
        for id in without { try drop(id) }
        for (question, words) in answers { try answer(question, words) }
        guard !state.isOver else { return }   // the rest was merged already
        guard tasks.contains(where: { !$0.state.isOver }) else {
            throw RPCError.refused("There is no task to start yet.")
        }
        let apart = questions.filter { answers[$0.id] != nil && $0.connects != nil && $0.answer != Self.connect }
        for at in tasks.indices { tasks[at].allowed = !apart.contains { $0.holds.contains(tasks[at].id) } }
        if [.draft, .later].contains(state) { state = .running }
    }

    /// Puts a tree the user hasn't started under Later, as it is.
    public mutating func putOff() throws {
        try open()
        guard [.draft, .later].contains(state) else { throw RPCError.refused("It has started: hold it instead.") }
        guard tasks.contains(where: { !$0.state.isOver }) else {
            throw RPCError.refused("There is no task to keep for later yet.")
        }
        state = .later
    }

    /// Records where a task got to, and ends the tree with its last one. What was found out about the task as it was
    /// `seen` says nothing once it is another.
    public mutating func move(_ id: String, seen: TreeTask? = nil, _ edit: (inout TreeTask) -> Void) {
        guard let at = tasks.firstIndex(where: { $0.id == id }), seen == nil || seen == tasks[at] else { return }
        edit(&tasks[at])
        settle()
    }

    private mutating func settle() {
        guard [.running, .paused].contains(state), tasks.contains(where: { $0.state == .merged }),
            tasks.allSatisfy(\.state.isOver)
        else { return }
        (state, changed) = (.done, Date())
    }

    func open() throws {
        guard !state.isOver else { throw RPCError.refused("That goal is over: begin a new one.") }
    }
    func index(_ id: String) throws -> Int {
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
