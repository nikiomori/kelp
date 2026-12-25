import Core
import Foundation

/// The coding agent a pull request says it was made by, as agents mark their work: the link one leaves in the
/// description, or the name its cloud agent starts the branch with. Only an agent's own marks count, never the wording.
enum PRAgent {
    /// By agent id, what only that agent writes into a description. Claude Code's line counts with its link alone, so
    /// a description that talks about the line isn't taken for one that has it.
    private static let marks: [(id: String, mark: String)] = [
        (Session.claudeAgent, "Generated with [Claude Code]("), ("cursor", "https://cursor.com/agents/"),
        ("cursor", "https://cursor.com/background-agent?"), (Session.codexAgent, "https://chatgpt.com/codex/tasks/")
    ]
    /// The agents whose branches start with their id and a slash.
    private static let branches: Set = [Session.claudeAgent, Session.codexAgent, "copilot", "cursor"]

    static func named(body: String?, branch: String) -> String? {
        if let body, let left = marks.first(where: { body.contains($0.mark) }) { return left.id }
        let parts = branch.split(separator: "/", maxSplits: 1).map(String.init)
        return parts.count == 2 && branches.contains(parts[0]) ? parts[0] : nil
    }
}
