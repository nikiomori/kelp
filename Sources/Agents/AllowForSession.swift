import Core
import Foundation

extension Hooks {
    /// Returns in words what the agent's own "don't ask again" would allow for the rest of this chat, such as "npm
    /// test commands" or "every edit", or nil when it offers none. Claude Code sends its offers with the question
    /// (`permission_suggestions`), and Kelp's answer "session" hands them back kept for this session only. Codex offers
    /// it in its menu for a command or a patch. An offer Kelp can't put in words hides the answer, so nothing is
    /// allowed unseen.
    public static func allowsForSession(_ notification: JSONValue, codex: Bool) -> String? {
        guard notification["notification_type"]?.string == "permission_request" else { return nil }
        let tool = notification["tool_name"]?.string ?? ""
        if codex { return tool == "Bash" ? "this command" : tool == "apply_patch" ? "these files" : nil }
        guard tool != "AskUserQuestion", let offers = notification["permission_suggestions"]?.array, !offers.isEmpty
        else { return nil }
        let words = offers.map(words(of:))
        guard !words.contains(nil) else { return nil }
        return words.compactMap(\.self).joined(separator: " and ")
    }

    private static func words(of offer: JSONValue) -> String? {
        switch offer["type"]?.string {
        case "setMode": return offer["mode"]?.string == "acceptEdits" ? "every edit" : nil
        case "addDirectories":
            let folders = offer["directories"]?.array?.compactMap(\.string) ?? []
            let names = folders.map { ($0 as NSString).abbreviatingWithTildeInPath }
            return names.isEmpty ? nil : "files in " + names.joined(separator: ", ")
        case "addRules":
            guard offer["behavior"]?.string == "allow", let rules = offer["rules"]?.array, !rules.isEmpty else {
                return nil
            }
            return rules.map(words(ofRule:)).joined(separator: ", ")
        default: return nil
        }
    }

    private static func words(ofRule rule: JSONValue) -> String {
        let tool = rule["toolName"]?.string ?? ""
        let name = tool.hasPrefix("mcp__") ? tool.dropFirst(5).replacingOccurrences(of: "__", with: ": ") : tool
        guard let content = rule["ruleContent"]?.string, !content.isEmpty else { return "every use of \(name)" }
        switch tool {
        case "Bash":
            for wild in [":*", " *", "*"] where content.hasSuffix(wild) {
                return content.dropLast(wild.count).trimmingCharacters(in: .whitespaces) + " commands"
            }
            return content
        case "WebFetch" where content.hasPrefix("domain:"): return "pages on " + content.dropFirst(7)
        default: return "\(name)(\(content))"
        }
    }
}
