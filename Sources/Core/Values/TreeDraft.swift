import Foundation

// A task whose work people will see begins with a draft (`TreeTask.Landing.draft`): its agent draws it, the user picks
// or says what should be different, and only what they said OK to is built.

/// What an agent drew for the user to look at before it builds anything.
public struct TreeDraft: Codable, Sendable, Equatable {
    /// The most ways one draft shows, and the most parts it lets the user switch.
    public static let most = 4

    /// One way to do it.
    public struct Option: Codable, Sendable, Equatable {
        public var name: String, why: String?
        /// The file of its picture.
        public var picture: String?
        public init(name: String, why: String? = nil, picture: String? = nil) {
            (self.name, self.why, self.picture) = (name, why, picture)
        }
    }
    /// Something the user can have or leave out, whichever way they pick.
    public struct Part: Codable, Sendable, Equatable {
        public var name: String, isOn: Bool
        public init(name: String, isOn: Bool) { (self.name, self.isOn) = (name, isOn) }
    }

    /// The first draft of a task is 1.
    public var number = 0
    /// What the user is asked, in a line. From the second draft on, what is different.
    public var words: String
    /// The ways to choose from, the one the agent would take first.
    public var options: [Option], parts: [Part]
    /// Pictures only to look at. One with no name is the draft itself.
    public var views: [Option]
    /// A file that shows the whole of it.
    public var page: String?
    public var made = Date()

    public init(words: String, options: [Option], views: [Option] = [], parts: [Part] = [], page: String? = nil) {
        (self.words, self.options, self.views, self.parts, self.page) = (words, options, views, parts, page)
    }
}

/// The user's OK for a draft, as they picked it.
public struct TreeDraftOK: Codable, Sendable, Equatable {
    public var draft: Int, option: String?, parts: [TreeDraft.Part]
    public var at = Date()
    public init(draft: Int, option: String?, parts: [TreeDraft.Part]) {
        (self.draft, self.option, self.parts) = (draft, option, parts)
    }
    /// What was picked, for an agent to read: "draft 2, “At the top”, with “Also as a picture”".
    public var asText: String {
        func names(_ isOn: Bool) -> String {
            parts.filter { $0.isOn == isOn }.map { "“\($0.name)”" }.joined(separator: ", ")
        }
        let picked = [option.map { "“\($0)”" }, names(true).isEmpty ? nil : "with \(names(true))"]
        let left = names(false).isEmpty ? nil : "without \(names(false))"
        return (["draft \(draft)"] + (picked + [left]).compactMap(\.self)).joined(separator: ", ")
    }
}

/// What was said about a draft: by the user, or by the manager as it passed that on.
public struct TreeTalk: Codable, Sendable, Equatable {
    public enum Who: String, Codable, Sendable, CaseIterable { case user, manager }
    public var who: Who, words: String, draft: Int
    public var at = Date()
    /// Kelp's copies of the pictures that came with the words.
    public var files: [String]?
    public init(who: Who, words: String, draft: Int, files: [String]? = nil) {
        (self.who, self.words, self.draft, self.files) = (who, words, draft, files)
    }
}

extension TreeTask {
    /// Whether its agent is to draw it, not to build it yet.
    public var isDrawn: Bool { lands == .draft && approved == nil }
    /// The draft to look at now.
    public var draft: TreeDraft? { drafts?.last }
}

extension TaskTree {
    /// Whether `task` waits for the user to look at its draft. One they said something about waits again once the
    /// manager, in Agents Overview's `chat`, is through with their words and has asked its agent for nothing, and them
    /// for nothing about it.
    public func asksDraft(_ task: TreeTask, in chat: Session?, now: Date = Date()) -> Bool {
        guard !state.isOver, task.state == .drafted, let draft = task.draft else { return false }
        guard let said = task.talk?.last, said.who == .user, said.draft == draft.number else { return true }
        if question(holding: task) != nil || chat?.status.isAtWork == true { return false }
        return now >= max(said.at + 30, (chat?.statusAt ?? .distantPast) + 5)
    }

    /// Shows the user what `task`'s agent drew.
    public mutating func show(_ draft: TreeDraft, of task: String) throws {
        let at = try drawn(task)
        guard !draft.words.allSatisfy(\.isWhitespace) else {
            throw RPCError.invalidParams("Say in a line what the user is to look at.")
        }
        guard !draft.options.isEmpty || !draft.views.isEmpty || draft.page != nil else {
            throw RPCError.invalidParams("A draft needs a picture: --option \"At the top: why\" --picture top.png.")
        }
        let names = draft.options.map(\.name) + draft.parts.map(\.name)
        guard Set(names).count == names.count, !names.contains(where: { $0.allSatisfy(\.isWhitespace) }) else {
            throw RPCError.invalidParams("Give each option and part a name of its own.")
        }
        guard [draft.options.count, draft.views.count, draft.parts.count].allSatisfy({ $0 <= TreeDraft.most }) else {
            throw RPCError.invalidParams(
                "A draft shows \(TreeDraft.most) options at most, and as many views and parts.")
        }
        var draft = draft
        draft.number = (tasks[at].draft?.number ?? 0) + 1
        tasks[at].drafts = (tasks[at].drafts ?? []) + [draft]
        (tasks[at].state, tasks[at].note) = (.drafted, nil)
    }

    /// Notes what the user said about the draft of `task`, and the pictures they put with it. Returns which draft that
    /// was.
    public mutating func say(_ words: String, _ files: [String]? = nil, aboutDraftOf task: String) throws -> Int {
        let at = try drafted(task), number = tasks[at].draft?.number ?? 0
        tasks[at].talk = (tasks[at].talk ?? []) + [.init(who: .user, words: words, draft: number, files: files)]
        return number
    }

    /// Has `task` drawn again, with what is to be different.
    public mutating func revise(_ task: String, _ words: String) throws {
        let at = try drafted(task)
        guard !words.allSatisfy(\.isWhitespace) else { throw RPCError.invalidParams("Say what is to be different.") }
        tasks[at].talk =
            (tasks[at].talk ?? []) + [.init(who: .manager, words: words, draft: tasks[at].draft?.number ?? 0)]
        (tasks[at].state, tasks[at].handed) = (.working, Date())
    }

    /// The user's OK for draft `number` of `task`, with the option and the parts they picked. It is built now.
    public mutating func approve(_ task: String, draft number: Int, option: String?, parts: [String]) throws {
        let at = try drafted(task)
        guard let draft = tasks[at].draft, draft.number == number else {
            throw RPCError.refused("There is a newer draft. Look at that one.")
        }
        guard option == nil ? draft.options.count < 2 : draft.options.contains(where: { $0.name == option }) else {
            throw RPCError.invalidParams("Pick one of: \(draft.options.map(\.name).joined(separator: ", ")).")
        }
        if let odd = parts.first(where: { part in !draft.parts.contains { $0.name == part } }) {
            throw RPCError.invalidParams("The draft has no part “\(odd)”.")
        }
        tasks[at].approved = TreeDraftOK(
            draft: number, option: option ?? draft.options.first?.name,
            parts: draft.parts.map { .init(name: $0.name, isOn: parts.contains($0.name)) })
        (tasks[at].state, tasks[at].handed) = (.working, Date())
    }

    /// Says how the work of a task that hasn't started will land. The user picks that beside the task, so it needs no
    /// other OK from them.
    public mutating func land(_ task: String, _ landing: TreeTask.Landing) throws {
        try open()
        let at = try index(task)
        guard tasks[at].state == .planned else {
            throw RPCError.refused("“\(task)” is \(tasks[at].state.rawValue): it has started.")
        }
        tasks[at].lands = landing
    }

    /// A task whose agent may show a draft: one it is to draw, stuck or not, or draws again.
    private func drawn(_ task: String) throws -> Int {
        try open()
        let at = try index(task)
        guard tasks[at].isDrawn, [.working, .drafted, .stuck].contains(tasks[at].state) else {
            throw RPCError.refused("No draft is asked for here. Build it.")
        }
        return at
    }
    private func drafted(_ task: String) throws -> Int {
        try open()
        let at = try index(task)
        guard tasks[at].state == .drafted else { throw RPCError.refused("“\(task)” has no draft to answer now.") }
        return at
    }
}
