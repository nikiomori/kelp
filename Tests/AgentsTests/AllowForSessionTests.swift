import Core
import Foundation
import Testing

@testable import Agents

private func rule(_ tool: String, _ content: String? = nil) -> JSONValue {
    .obj(["toolName": .string(tool), "ruleContent": content.map(JSONValue.string) ?? .null])
}
private func rules(_ list: JSONValue..., behavior: String = "allow") -> JSONValue {
    .obj(["type": "addRules", "rules": .array(list), "behavior": .string(behavior), "destination": "localSettings"])
}
private func folders(_ paths: String...) -> JSONValue {
    .obj(["type": "addDirectories", "directories": .array(paths.map(JSONValue.string))])
}
private func asks(_ tool: String, offers: [JSONValue]?) -> JSONValue {
    .obj([
        "notification_type": "permission_request", "tool_name": .string(tool),
        "permission_suggestions": offers.map(JSONValue.array) ?? .null
    ])
}

/// This Session says in words what the agent offers to stop asking about, and isn't offered when the agent offers
/// nothing, or something Kelp can't put in words (that would be allowed unseen).
@Test(
    arguments: [
        (asks("Bash", offers: [rules(rule("Bash", "npm test:*"))]), false, "npm test commands"),
        (asks("Bash", offers: [rules(rule("Bash", "rm -rf node_modules"))]), false, "rm -rf node_modules"),
        (
            asks("Edit", offers: [.obj(["type": "setMode", "mode": "acceptEdits", "destination": "session"])]), false,
            "every edit"
        ),
        (asks("WebFetch", offers: [rules(rule("WebFetch", "domain:github.com"))]), false, "pages on github.com"),
        (
            asks("mcp__linear__create_issue", offers: [rules(rule("mcp__linear__create_issue"))]), false,
            "every use of linear: create_issue"
        ),
        (asks("Read", offers: [folders(NSHomeDirectory() + "/site")]), false, "files in ~/site"),
        (
            asks("Bash", offers: [rules(rule("Bash", "npm test:*")), rules(rule("Bash", "npm run build:*"))]), false,
            "npm test commands and npm run build commands"
        ),
        (asks("Bash", offers: nil), false, nil),   // no offer
        (asks("Bash", offers: []), false, nil),
        (asks("Bash", offers: [rules(rule("Bash", "npm test:*"), behavior: "deny")]), false, nil),
        (asks("Bash", offers: [rules(rule("Bash", "npm test:*")), .obj(["type": "removeRules"])]), false, nil),
        (asks("Edit", offers: [.obj(["type": "setMode", "mode": "bypassPermissions"])]), false, nil),
        (asks("AskUserQuestion", offers: [rules(rule("Bash", "ls"))]), false, nil),   // a question, not a permission
        (asks("Bash", offers: nil), true, "this command"),   // Codex offers it in its menu
        (asks("apply_patch", offers: nil), true, "these files"),
        (asks("WebSearch", offers: nil), true, nil),
        (.obj(["notification_type": "permission_prompt", "message": "Claude needs your permission"]), false, nil)
    ] as [(JSONValue, Bool, String?)])
func thisSessionSaysWhatItAllows(asked: JSONValue, codex: Bool, words: String?) {
    #expect(Hooks.allowsForSession(asked, codex: codex) == words)
}
