import Core
import Foundation

/// What a hook says in its payload.
extension Hooks {
    /// Notifications that ask the user nothing, by Claude Code's `notification_type`. They are the "waiting for your
    /// input" that it repeats a minute after a turn ends (Qwen Code too), a login that went through, a background agent
    /// that finished, a push Claude sent, computer use starting or ending, a resume after a plan limit, a refusal
    /// fallback, a keychain that failed, a plugin's notification, and an MCP server's question that was answered or
    /// declined. Any other type, or none, is a permission or a question.
    static let informational: Set<String> = [
        "idle_prompt", "auth_success", "agent_completed", "push_notification", "computer_use_enter",
        "computer_use_exit",
        "quota_auto_resume_fired", "quota_auto_resume_stale", "quota_auto_resume_disabled", "model_refusal_fallback",
        "auth_storage_failure", "plugin_notification", "elicitation_complete", "elicitation_response"
    ]
    public static func isInformational(_ payload: JSONValue) -> Bool {
        payload["notification_type"]?.string.map(informational.contains) == true || atPrompt(payload)
    }

    /// The agent says it has been sitting at its prompt.
    public static func atPrompt(_ payload: JSONValue) -> Bool {
        payload["notification_type"]?.string == "idle_prompt"
            || payload["message"]?.string?.hasPrefix("Claude is waiting for your input") == true
    }

    /// Returns what a StopFailure says ended the turn (an overloaded API, a lost login). It becomes the row's error,
    /// unless it's a plan limit. Qwen Code has it in brackets. Claude Code's stays as its conversation has it.
    public static func failure(_ payload: JSONValue) -> String? {
        guard payload["notification_type"]?.string == "stop_failure" else { return nil }
        let words = payload["message"]?.string ?? ""
        return words.hasPrefix("[") ? ProviderError.words(words) : words
    }

    /// Whether a StopFailure passes by itself: the API overloaded or failing, or a dropped connection. A login, a bill
    /// or a request the API refused doesn't pass, and a "continue" only repeats it. The agent has already retried for a
    /// while by then.
    public static func passes(_ payload: JSONValue) -> Bool {
        guard payload["notification_type"]?.string == "stop_failure" else { return false }
        switch payload["error"]?.string {
        case "overloaded", "server_error", "rate_limit": return true
        case "unknown":
            let text = payload["message"]?.string?.lowercased() ?? ""
            return text.contains("connection") || text.contains("timed out")
        default: return false
        }
    }

    /// Returns the plan limit that a StopFailure says ended the turn. Only a StopFailure counts, because the same words
    /// in a reply or a file stop nothing.
    public static func limitHit(_ payload: JSONValue) -> LimitScreens.Reading? {
        guard payload["notification_type"]?.string == "stop_failure", let text = payload["message"]?.string else {
            return nil
        }
        return LimitScreens.parse(text).first { $0.percent >= 100 }
    }

    /// Whether the user cut short the turn that a Stop ends, with a stop or a No, as the plugins say (`reporter`). No
    /// other agent sends a Stop after one.
    public static func cutShort(_ payload: JSONValue) -> Bool { payload["notification_type"]?.string == "interrupted" }
}
