import Foundation

/// Where each agent keeps its own files (usage logs, conversations, trusted folders, account profiles), taking into
/// account the variables that move them. This is the only place that knows. Kelp only reads these folders and never
/// writes there.
public enum AgentHome {
    /// For each agent id: the variable that moves the agent's folder, the folder under the home dir when that variable
    /// isn't set, and the subfolder inside.
    private static let known: [String: (variable: String?, fallback: String, inside: String)] = [
        Session.claudeAgent: ("CLAUDE_CONFIG_DIR", ".claude", ""), Session.codexAgent: ("CODEX_HOME", ".codex", ""),
        "grok": ("GROK_HOME", ".grok", ""), "kimi": ("KIMI_CODE_HOME", ".kimi-code", ""),
        "pi": ("PI_CODING_AGENT_DIR", ".pi/agent", ""), "omp": ("PI_CODING_AGENT_DIR", ".omp/agent", ""),
        "qwen": ("QWEN_HOME", ".qwen", ""), "copilot": ("COPILOT_HOME", ".copilot", ""),
        "droid": ("FACTORY_HOME_OVERRIDE", "", ".factory"),
        // GEMINI_CLI_HOME stands in for the home dir, which holds .gemini.
        "gemini": ("GEMINI_CLI_HOME", "", ".gemini"), "antigravity": (nil, "", ".gemini/antigravity-cli"),
        // CURSOR_CONFIG_DIR moves its settings and chats, but not the account, which is in the keychain.
        "cursor": (nil, ".cursor", ""),
        // XDG_DATA_HOME moves every program's data, not only its.
        "muse": (nil, ".local/share/muse", ""), "fx": ("FX_HOME", ".fx", ""),
        "hermes": ("HERMES_HOME", ".hermes", "")
    ]

    /// Returns the folder of `agent` under `env` (the session's environment or this process's). nil for an agent whose
    /// folder Kelp doesn't know.
    public static func dir(
        _ agent: String, env: [String: String] = ProcessInfo.processInfo.environment,
        home: String = NSHomeDirectory()
    ) -> URL? {
        guard let entry = known[agent] else { return nil }
        let base = entry.variable.flatMap { env[$0] } ?? (home as NSString).appendingPathComponent(entry.fallback)
        let url = URL(fileURLWithPath: base)
        return entry.inside.isEmpty ? url : url.appendingPathComponent(entry.inside)
    }

    /// Returns `dir` for an agent Kelp knows, under this process's environment.
    public static func root(_ agent: String) -> URL {
        dir(agent) ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("." + agent)
    }

    /// The variable that points `agent` at a folder of its own. An account profile sets it.
    public static func variable(_ agent: String) -> String? { known[agent]?.variable }

    /// Every variable that points an agent at a folder of its own: what picks the account it runs under.
    public static let variables = Set(known.values.compactMap(\.variable))
}
