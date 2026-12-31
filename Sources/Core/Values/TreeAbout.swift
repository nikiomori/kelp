import Foundation

/// What a message to the manager of the goals is about. The user's words come first, and this is its last paragraph, so
/// the manager knows which goal they mean and Agents Overview can show them without it.
public enum TreeAbout: Sendable, Equatable {
    /// A new goal, in a project by its name. `after` is the goal it goes on from.
    case goal(project: String, after: String?)
    /// Something more to a goal.
    case tree
    /// What should be different in a draft of a task.
    case draft(Int, task: String)
    /// The answer to a question, and the tasks that waited for it, by their ids.
    case answer(String, holds: [String])

    /// What the manager reads in place of words when only pictures were sent.
    public static let onlyPicture = "(They sent only the picture.)"

    private static let goal = HeldRegex(
        /This is a goal for a task tree: ([^ ,]+), in the project (.+?)\.(?: .*)?/)
    private static let goesOn = HeldRegex(/It goes on from the tree ([^ ,]+), which is over\.$/)
    private static let more = HeldRegex(/This is about the task tree ([^ ]+)\./)
    private static let drawn = HeldRegex(/This is about draft (\d+) of “(.+)”, a task of the tree ([^ ]+)\./)
    private static let answered = HeldRegex(/(?s)This answers “(.+?)”, about (.*)the task tree ([^ ]+)\./)
    private static let held = HeldRegex(/“([^”]+)”/)

    /// The paragraph, for the tree `id`.
    public func line(_ id: String) -> String {
        let id = id.prefix(8)
        switch self {
        case .goal(let project, let after):
            let more = after.map { " It goes on from the tree \($0.prefix(8)), which is over." } ?? ""
            return "This is a goal for a task tree: \(id), in the project \(project).\(more)"
        case .tree: return "This is about the task tree \(id)."
        case .draft(let number, let task):
            return "This is about draft \(number) of “\(task)”, a task of the tree \(id)."
        case .answer(let question, let holds):
            let held = holds.isEmpty ? "" : "\(holds.map { "“\($0)”" }.joined(separator: ", ")) in "
            return "This answers “\(question)”, about \(held)the task tree \(id)."
        }
    }

    /// `message` without that paragraph, what it says, and the first letters of the tree's id. nil when it has none.
    public static func read(_ message: String) -> (words: String, about: TreeAbout, tree: String)? {
        // The answer to a question in several paragraphs has them all in it.
        let start =
            message.range(of: "\n\nThis answers “", options: .backwards)
            ?? message.range(of: "\n\n", options: .backwards)
        guard let start else { return nil }
        let words = String(message[..<start.lowerBound])
        let line = message[start.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        if let found = line.wholeMatch(of: goal.regex) {
            let after = line.firstMatch(of: goesOn.regex)
            return (words, .goal(project: String(found.2), after: after.map { String($0.1) }), String(found.1))
        }
        if let found = line.wholeMatch(of: more.regex) {
            return (words, .tree, String(found.1))
        }
        if let found = line.wholeMatch(of: drawn.regex) {
            return (words, .draft(Int(found.1) ?? 1, task: String(found.2)), String(found.3))
        }
        if let found = line.wholeMatch(of: answered.regex) {
            let holds = found.2.matches(of: held.regex).map { String($0.1) }
            return (words, .answer(String(found.1), holds: holds), String(found.3))
        }
        return nil
    }
}

/// What a task's agent is told after its first message, by how that begins.
public enum TaskTold: Sendable, Equatable {
    /// Its pull request isn't right yet, in the manager's words.
    case back(String)
    /// Its draft is to change, or was said OK to. The task keeps those words itself (`TreeTask.talk`, `approved`).
    case draft
    /// What stands in the way of the pull request that Kelp follows for its chat: a failed check, a conflict.
    case followed

    public static let followStart = "Kelp follows this pull request until it is merged. "
    public static let backStart = "Your pull request isn't right yet: ", backEnd = "\n\nPut that right and push it"
    public static let redrawStart = "Change the draft before anything is built. "
    public static let okStart = "The user said OK to draft "

    public init?(_ message: String) {
        if message.hasPrefix(Self.backStart) {
            let words = message.dropFirst(Self.backStart.count)
            self = .back(String(words[..<(words.range(of: Self.backEnd)?.lowerBound ?? words.endIndex)]))
        } else if message.hasPrefix(Self.redrawStart) || message.hasPrefix(Self.okStart) {
            self = .draft
        } else if message.hasPrefix(Self.followStart) {
            self = .followed
        } else {
            return nil
        }
    }
}
