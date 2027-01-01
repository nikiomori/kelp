import Foundation

/// How far an agent's turn is, and what it left running in the background.
extension Session {
    /// True while an agent works on a turn: closing its tab stops the turn (`session.hold` types Esc), and Undo brings
    /// back the chat but not the turn, so Kelp asks first.
    public var isMidTurn: Bool { isAgent && status == .working }
    /// Whether closing its tab stops a turn. A bot's goes on in OpenBot.
    public var stopsWhenClosed: Bool { isMidTurn && bot == nil }
    /// True when the agent's turn is over and the session stays working only until the awaited command ends. This is
    /// never the case while the agent asks, nor for a server, because `awaiting` comes from a Stop hook.
    public var waitsForCommand: Bool { status == .working && awaiting != nil }
    /// True while the agent has answered and only work it started still runs (`answered`).
    public var answeredAtWork: Bool { status == .working && answered == true }
    /// The commands running in the background beside the agent, one per line. The command the agent waits for is left
    /// out, because that is what the agent is doing, unless it has answered. Empty once the session's program is gone.
    public var aside: [String] { asideWhole.map(AgentCommand.short) }
    public var asideCount: Int { asideWhole.count }
    private var asideWhole: [String] {
        guard status != .exited, status != .paused else { return [] }
        return (background ?? []).filter { !waitsForCommand || answeredAtWork || $0 != awaiting }
    }
    /// The tooltip for the session's tab and for the background-commands mark. It names the commands, which no row or
    /// tab has room for.
    public var backgroundTip: String? {
        let awaited =
            waitsForCommand && !answeredAtWork
            ? awaiting.map { [String(localized: "Waits for its command:"), AgentCommand.short($0)] } : nil
        let aside = aside
        let lines = (awaited ?? []) + (aside.isEmpty ? [] : [String(localized: "Running in the background:")] + aside)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

extension Session {
    /// Whether Kelp reads the turns of this agent's conversations.
    public static func readsTurns(of agent: String?) -> Bool {
        [
            claudeAgent, codexAgent, "omp", "pi", "grok", "antigravity", "copilot", "opencode", "kilo", "droid", "qwen",
            "crush", "cursor", "muse", "fx", "hermes"
        ].contains(agent) || Bot.id(ofAgent: agent) != nil
    }
}
