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
        (asks("Bash", offers: [rules(rule("Bash", "npm test:*"))]), "npm test commands"),
        (asks("Bash", offers: [rules(rule("Bash", "rm -rf node_modules"))]), "rm -rf node_modules"),
        (
            asks("Edit", offers: [.obj(["type": "setMode", "mode": "acceptEdits", "destination": "session"])]),
            "every edit"
        ),
        (asks("WebFetch", offers: [rules(rule("WebFetch", "domain:github.com"))]), "pages on github.com"),
        (
            asks("mcp__linear__create_issue", offers: [rules(rule("mcp__linear__create_issue"))]),
            "every use of linear: create_issue"
        ),
        (asks("Read", offers: [folders(NSHomeDirectory() + "/site")]), "files in ~/site"),
        (
            asks("Bash", offers: [rules(rule("Bash", "npm test:*")), rules(rule("Bash", "npm run build:*"))]),
            "npm test commands and npm run build commands"
        ),
        (asks("Bash", offers: nil), nil),   // no offer
        (asks("Bash", offers: []), nil),
        (asks("Bash", offers: [rules(rule("Bash", "npm test:*"), behavior: "deny")]), nil),
        (asks("Bash", offers: [rules(rule("Bash", "npm test:*")), .obj(["type": "removeRules"])]), nil),
        (asks("Edit", offers: [.obj(["type": "setMode", "mode": "bypassPermissions"])]), nil),
        (asks("AskUserQuestion", offers: [rules(rule("Bash", "ls"))]), nil),   // a question, not a permission
        (asks("apply_patch", offers: nil), nil),   // Codex's menu has its answers
        (.obj(["notification_type": "permission_prompt", "message": "Claude needs your permission"]), nil)
    ] as [(JSONValue, String?)])
func thisSessionSaysWhatItAllows(asked: JSONValue, words: String?) {
    #expect(Hooks.allowsForSession(asked) == words)
}
