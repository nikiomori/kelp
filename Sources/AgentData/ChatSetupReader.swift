import Core
import Foundation

/// Reads what a chat runs with from the lines of its file, oldest first: the last one that says so counts.
struct ChatSetupReader: Sendable {
    private(set) var setup = ChatSetup()
    /// The time of the last message or tool's result, and of the one the last answer came after.
    private var asked: String?, answered: String?
    /// Whom Codex asks, which goes on after its plan mode.
    private var asks: ChatSetup.Mode?
    /// How many tokens a provider's model takes, for pi, whose chats don't say.
    var window: @Sendable (_ provider: String, _ model: String) -> Int? = { ModelWindows.pi($0, $1) }
    // Claude Code's own words after /model and /effort. A model set between two turns is in no reply yet.
    private static let modelSet = HeldRegex(
        #/
        Set\ model\ to\ `?([^`\n]+?)`?(?:\ \(default\))?
        (?:\ for\ this\ session\ only|\ and\ saved\ [^`\n]*?)?(?:\ with\ `?(\w+)`?\ effort)?<\/
        /#)
    private static let effortSet = HeldRegex(/Set effort level to (\w+)/)

    /// `setup`, with the time it counts from.
    var dated: ChatSetup {
        var dated = setup
        dated.asked = JSONL.date(answered)
        return dated
    }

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
            answered = asked
        case "message":   // pi, oh-my-pi
            let message = entry["message"] as? [String: Any]
            if message?["role"] as? String == "assistant", let model = message?["model"] as? String {
                setup.model = model
                // A turn that failed or was stopped has nothing counted.
                let used = (message?["usage"] as? [String: Any])?["totalTokens"] as? Int ?? 0
                if used > 0, let provider = message?["provider"] as? String {
                    setup.context = window(provider, model).map { .init(used: used, window: $0) }
                }
            }
        case "compaction": setup.context = nil   // pi's: how much is left shows with the next answer
        case "model_change":
            if let model = (entry["modelId"] ?? entry["model"]) as? String { setup.model = model }
        case "thinking_level_change":
            setup.effort = entry["thinkingLevel"] as? String
            answered = entry["timestamp"] as? String
        case "context":   // of the agents `ChatLines` rewrites
            if let used = entry["used"] as? Int, let window = entry["window"] as? Int, window > 0 {
                setup.context = .init(used: used, window: window)
            }
        case "user", "system":
            if entry["type"] as? String == "user" { asked = entry["timestamp"] as? String }
            let said = (entry["message"] as? [String: Any])?["content"] as? String ?? entry["content"] as? String
            if let said, said.hasPrefix("<local-command-stdout>Set ") {
                readSet(said)
                answered = entry["timestamp"] as? String   // set in its terminal, that counts from here on
            }
        case "turn_context":
            if let model = payload?["model"] as? String { setup.model = model }
            if let effort = payload?["effort"] as? String { setup.effort = effort }
            // Codex: who is asked before a command runs: the person, a reviewer of its own, or nobody.
            if let policy = payload?["approval_policy"] as? String {
                let reviewer = payload?["approvals_reviewer"] as? String ?? "user"
                let free = (payload?["sandbox_policy"] as? [String: Any])?["type"] as? String == "danger-full-access"
                asks = policy == "never" ? free ? .bypassPermissions : .dontAsk : reviewer == "user" ? .manual : .auto
            }
            setup.mode = Self.plans(payload) ? .plan : asks
        case "event_msg" where payload?["type"] as? String == "thread_settings_applied":   // Codex, between two turns
            let settings = payload?["thread_settings"] as? [String: Any]
            if let model = settings?["model"] as? String { setup.model = model }
            // Its plan mode has an effort of its own, and the one from before is back after it.
            if let effort = settings?["reasoning_effort"] as? String { setup.effort = effort }
            setup.mode = Self.plans(settings) ? .plan : asks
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

    private static func plans(_ settings: Any?) -> Bool {
        let mode = (settings as? [String: Any])?["collaboration_mode"] as? [String: Any]
        return mode?["mode"] as? String == "plan"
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
