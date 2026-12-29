import Core
import Foundation

/// An agent's plan, which the chat has the text of where it was submitted for the user's yes. oh-my-pi writes it to a
/// file of its session's first and submits it by name; the others send it along (`ChatLines`).
struct PlanFiles {
    private static let submitted = HeldRegex(/\s*propose\s+([A-Za-z0-9_-]+)\s*/)
    /// What was written to each, by its address. nil once it was edited: the file itself has the text then.
    private var texts: [String: String?] = [:]
    /// Where each is on this Mac, and the calls that wrote them.
    private var files: [String: String] = [:], calls: [String: String] = [:]

    private static func isPlan(_ path: String) -> Bool { path.hasPrefix("local://") && path.hasSuffix("-plan.md") }

    /// Notes what a call does to a plan. Returns the text of the one it submits, "" for one that can't be read.
    /// Limit: on a host, a plan that was edited after it was written has no text here.
    mutating func called(_ id: Any?, _ name: String?, _ args: [String: Any]?) -> String? {
        switch name {
        case PlanAsk.tool: return args?["plan"] as? String ?? ""
        case "write", "edit":
            let patch = (args?["input"] as? String).map(ConversationTurns.files(ofPatch:)) ?? []
            for path in patch + [args?["path"] as? String].compactMap({ $0 }) where Self.isPlan(path) {
                texts[path] = .some(name == "write" ? args?["content"] as? String : nil)
                if let id = id as? String { calls[id] = path }
            }
        case "bash":
            guard let slug = (args?["command"] as? String)?.wholeMatch(of: Self.submitted.regex)?.1 else { return nil }
            let path = "local://\(slug)-plan.md"
            if let text = texts[path] ?? nil { return text }
            return files[path].flatMap { FileManager.default.contents(atPath: $0) }
                .map { String(decoding: $0, as: UTF8.self) } ?? ""
        default: break
        }
        return nil
    }

    mutating func returned(_ message: [String: Any]) {
        guard let path = (message["toolCallId"] as? String).flatMap({ calls[$0] }),
            let file = (message["details"] as? [String: Any])?["resolvedPath"] as? String
        else { return }
        files[path] = file
    }
}

/// Grok's plan: a file of its session's, which it submits with a call that says nothing of it.
struct GrokPlan {
    private var text: String?

    /// What a call does to the plan, or the plan it submits. The file goes by an address, as it is no file of the
    /// user's.
    mutating func read(_ call: (name: String, sent: [String: Any])) -> (name: String, sent: [String: Any]) {
        if call.name == "exit_plan_mode" { return (call.name, ["plan": text ?? ""]) }
        guard let path = call.sent["file_path"] as? String, path.hasSuffix("/plan.md"), path.contains("/sessions/%2F")
        else { return call }
        if let old = call.sent["old_string"] as? String, !old.isEmpty, let new = call.sent["new_string"] as? String {
            let every = call.sent["replace_all"] as? Bool == true
            text = text.map { $0.replacing(old, with: new, maxReplacements: every ? .max : 1) }
        } else {
            text = (call.sent["content"] ?? call.sent["new_string"]) as? String ?? text
        }
        return (call.name, call.sent.merging(["file_path": "local://plan.md"]) { $1 })
    }

    /// The plan that was approved, as the call that submitted it.
    static func approved(_ output: [String: Any]?) -> (name: String, sent: [String: String])? {
        ((output?["PlanReady"] as? [String: Any])?["plan_content"] as? String).map { ("exit_plan_mode", ["plan": $0]) }
    }

    /// What the user wants changed in it, typed at the plan and not as a prompt: it is what came of the call, or a
    /// prompt Grok wrote.
    static func changes(_ update: [String: Any]) -> String? {
        let came = (update["content"] as? [[String: Any]])?.compactMap { $0["content"] as? [String: Any] }
        let start = "The user wants to revise the plan. The user said:\n"
        return JSONL.texts(came ?? [update["content"] as? [String: Any] ?? [:]]).first { $0.hasPrefix(start) }
            .map { String($0.dropFirst(start.count)) }
    }
}
