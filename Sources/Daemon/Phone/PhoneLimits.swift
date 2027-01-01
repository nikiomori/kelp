import Core
import CoreUsage
import Foundation

/// What the phone's list shows at its foot, as the sidebar's foot does: each agent's fullest plan limit, in percent.
enum PhoneLimits {
    /// Returns one `{agent, name, share, window}` per agent that has used any of its plans, the fullest first, less
    /// those hidden from the Mac's foot (all of them when every one is hidden, as the Mac keeps them), or the fullest
    /// alone when the foot shows only that one. `window` is the fullest limit's window in seconds, where Kelp can tell
    /// it (the Mac's "5h", "wk"). `name` gives an agent's name from its id. A Codex window whose reset time has passed
    /// counts as empty, as it does on the Mac.
    static func shares(
        _ usage: UsageGet.Result, hidden: [String] = [], fullestOnly: Bool = false, name: (String) -> String,
        now: Double = Date().timeIntervalSince1970
    ) -> [JSONValue] {
        var fullest: [(agent: String, share: Double, kind: String?)] = []
        func add(_ agent: String, _ limits: [(kind: String, percent: Double)]) {
            let top = limits.max { $0.percent < $1.percent }
            fullest.append((agent, top?.percent ?? 0, top?.kind))
        }
        let claude = usage.plans?[Session.claudeAgent] ?? usage.claudeLimits ?? []
        add(Session.claudeAgent, claude.map { ($0.kind, $0.percent) })
        if let codex = usage.codex.first {
            let windows = [
                (codex.primaryUsedPercent, codex.primaryResetsAt, codex.primaryWindowMinutes, true),
                (codex.secondaryUsedPercent, codex.secondaryResetsAt, codex.secondaryWindowMinutes, false)
            ]
            add(
                Session.codexAgent,
                windows.map { used, reset, minutes, primary in
                    (
                        UsageGet.Codex.kind(minutes: minutes, primary: primary),
                        (reset ?? 0) > 0 && (reset ?? 0) < now ? 0 : used ?? 0
                    )
                })
        }
        for (agent, limits) in (usage.plans ?? [:]).sorted(by: { $0.key < $1.key })
        where agent != Session.claudeAgent && agent != Session.codexAgent {
            add(agent, limits.map { ($0.kind, $0.percent) })
        }
        let used = fullest.filter { $0.share > 0 }, kept = used.filter { !hidden.contains($0.agent) }
        let shown = (kept.isEmpty ? used : kept).enumerated()
            .sorted { ($1.element.share, $0.offset) < ($0.element.share, $1.offset) }.map(\.element)
        return shown.prefix(fullestOnly ? 1 : shown.count).map { agent, share, kind in
            var fields: [String: JSONValue] = [
                "agent": .string(agent), "name": .string(name(agent)), "share": .int(Int(min(100, share).rounded()))
            ]
            if let window = kind.flatMap(UsageGet.window) { fields["window"] = .int(Int(window)) }
            return .object(fields)
        }
    }

    /// An agent's name as the Mac's foot spells it: "Claude", not "Claude Code" (`UsageView.short`).
    static func short(_ name: String) -> String {
        let name = name.hasPrefix("GitHub ") ? String(name.dropFirst(7)) : name
        return [" Code", " CLI", " Agent"].reduce(name) { $0.hasSuffix($1) ? String($0.dropLast($1.count)) : $0 }
    }
}
