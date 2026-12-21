import Core
import Foundation

/// What the phone's list shows at its foot, as the sidebar's foot does: each agent's fullest plan limit, in percent.
enum PhoneLimits {
    /// Returns one `{agent, name, share}` per agent that has used any of its plans, the fullest first, less those
    /// hidden from the Mac's foot (all of them when every one is hidden, as the Mac keeps them), or the fullest alone
    /// when the foot shows only that one. `name` gives an agent's name from its id. A Codex window whose reset time
    /// has passed counts as empty, as it does on the Mac.
    static func shares(
        _ usage: UsageGet.Result, hidden: [String] = [], fullestOnly: Bool = false, name: (String) -> String,
        now: Double = Date().timeIntervalSince1970
    ) -> [JSONValue] {
        var fullest: [(String, Double)] = []
        let claude = usage.plans?[Session.claudeAgent] ?? usage.claudeLimits ?? []
        fullest.append((Session.claudeAgent, claude.map(\.percent).max() ?? 0))
        if let codex = usage.codex.first {
            let windows = [
                (codex.primaryUsedPercent, codex.primaryResetsAt),
                (codex.secondaryUsedPercent, codex.secondaryResetsAt)
            ]
            let used = windows.map { used, reset in (reset ?? 0) > 0 && (reset ?? 0) < now ? 0 : used ?? 0 }
            fullest.append((Session.codexAgent, used.max() ?? 0))
        }
        for (agent, limits) in (usage.plans ?? [:]).sorted(by: { $0.key < $1.key })
        where agent != Session.claudeAgent && agent != Session.codexAgent {
            fullest.append((agent, limits.map(\.percent).max() ?? 0))
        }
        let used = fullest.filter { $0.1 > 0 }, kept = used.filter { !hidden.contains($0.0) }
        let shown = (kept.isEmpty ? used : kept).enumerated()
            .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.map(\.element)
        return shown.prefix(fullestOnly ? 1 : shown.count).map { agent, share in
            .object([
                "agent": .string(agent), "name": .string(name(agent)),
                "share": .int(Int(min(100, share).rounded()))
            ])
        }
    }

    /// An agent's name as the Mac's foot spells it: "Claude", not "Claude Code" (`UsageView.short`).
    static func short(_ name: String) -> String {
        let name = name.hasPrefix("GitHub ") ? String(name.dropFirst(7)) : name
        return [" Code", " CLI", " Agent"].reduce(name) { $0.hasSuffix($1) ? String($0.dropLast($1.count)) : $0 }
    }
}
