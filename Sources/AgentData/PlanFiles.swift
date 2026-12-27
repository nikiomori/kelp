import Core
import Foundation

/// oh-my-pi's plans: it writes one to a file of its session's, and submits it by name for the user's yes. The chat has
/// the plan's text where it was submitted.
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
