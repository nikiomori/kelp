import Foundation

extension AgentMenu {
    /// What Claude Code reports of any dialog of its own (whether to make auto mode the default), which its dialog says
    /// better.
    public static let claudesReport = "dialog open"

    /// One of those that has no answers to choose from, only keys: its title, which stands under a line across the
    /// screen, and what the keys do as the last thing, on two rows in a narrow window as the title may be. Under the
    /// line of its prompt stands nothing but such hints.
    public static func claudes(_ screen: String) -> AgentMenu? {
        let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let line = rows.lastIndex(where: { !$0.isEmpty && $0.allSatisfy { $0 == "─" } }),
            let first = rows[line...].dropFirst().firstIndex(where: { !$0.isEmpty }),
            case let title = rows[first...].prefix(while: { !$0.isEmpty }),
            let keys = rows[title.endIndex...].split(separator: "").last,
            keys.joined(separator: " ").contains("esc to ")
        else { return nil }
        return AgentMenu(options: [], question: title.joined(separator: " "))
    }
}
