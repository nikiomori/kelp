import Core
import Foundation

/// Reads what a chat runs with from the lines of its file, oldest first: the last one that says so counts.
struct ChatSetupReader {
    private(set) var setup = ChatSetup()
    // Claude Code's own words after /model and /effort. A model set between two turns is in no reply yet.
    private static let modelSet = HeldRegex(
        #/
        Set\ model\ to\ `?([^`\n]+?)`?(?:\ \(default\))?
        (?:\ for\ this\ session\ only|\ and\ saved\ [^`\n]*?)?(?:\ with\ `?(\w+)`?\ effort)?<\/
        /#)
    private static let effortSet = HeldRegex(/Set effort level to (\w+)/)

    mutating func read(_ entry: [String: Any]) {
        guard entry["isSidechain"] as? Bool != true else { return }
        if let mode = entry["permissionMode"] as? String {
            setup.mode = mode == "default" ? .manual : .init(rawValue: mode)
        }
        let payload = entry["payload"] as? [String: Any]
        switch entry["type"] as? String {
        case "assistant":
            // "<synthetic>" is Claude Code's own line about an error.
            if let model = (entry["message"] as? [String: Any])?["model"] as? String, !model.hasPrefix("<") {
                setup.model = model
            }
            if let effort = entry["effort"] as? String { setup.effort = effort }
        case "message":   // pi, oh-my-pi
            let message = entry["message"] as? [String: Any]
            if message?["role"] as? String == "assistant", let model = message?["model"] as? String {
                setup.model = model
            }
        case "model_change":
            if let model = (entry["modelId"] ?? entry["model"]) as? String { setup.model = model }
        case "thinking_level_change":
            setup.effort = entry["thinkingLevel"] as? String
        case "context":   // of the agents `ChatLines` rewrites
            if let used = entry["used"] as? Int, let window = entry["window"] as? Int, window > 0 {
                setup.context = .init(used: used, window: window)
            }
        case "user", "system":
            let said = (entry["message"] as? [String: Any])?["content"] as? String ?? entry["content"] as? String
            if let said, said.hasPrefix("<local-command-stdout>Set ") { readSet(said) }
        case "turn_context":
            if let model = payload?["model"] as? String { setup.model = model }
            if let effort = payload?["effort"] as? String { setup.effort = effort }
        case "event_msg" where payload?["type"] as? String == "token_count":
            let info = payload?["info"] as? [String: Any], last = info?["last_token_usage"] as? [String: Any]
            if let used = last?["total_tokens"] as? Int,
                let window = info?["model_context_window"] as? Int, window > 0
            {
                setup.context = .init(used: used, window: window)
            }
        default: break
        }
    }

    private mutating func readSet(_ said: String) {
        if let model = said.firstMatch(of: Self.modelSet.regex) {
            setup.model = String(model.1)
            if let effort = model.2 { setup.effort = String(effort) }
        } else if let effort = said.firstMatch(of: Self.effortSet.regex) {
            setup.effort = String(effort.1)
        }
    }
}
