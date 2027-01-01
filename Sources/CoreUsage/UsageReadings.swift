import Core
import Foundation

public struct LimitsEvent: RPCEvent, Equatable {
    public static let name = "event.limits"
    public var usage: UsageGet.Result
    public init(usage: UsageGet.Result) { self.usage = usage }
}

extension UsageGet {
    /// Returns a limit window's length from its kind. A month counts as 30 days, which is the 43 200 minutes Codex's
    /// free plan states itself. A "day" is OpenRouter's free requests, counted over the UTC day.
    public static func window(_ kind: String) -> TimeInterval? {
        let lowered = kind.lowercased()
        return kind == "session"
            ? 5 * 3600
            : kind == "day"
                ? 86400 : lowered.contains("week") ? 7 * 86400 : lowered.contains("month") ? 30 * 86400 : nil
    }
}

extension UsageGet.Result {
    /// One plan limit, from whichever source has it. It holds when the limit resets (if that can be told), how long its
    /// window is, and when the agent last showed it (nil when not known).
    public struct Reading: Sendable, Equatable {
        public var agent: String, limit: UsageGet.Limit, resetAt: Date?, window: TimeInterval?, readAt: Date?
    }

    /// Returns every limit the agents report, as the sidebar's rings show them. The readings come from the /usage
    /// screens, from Claude's printed percentages when its screen wasn't read, and from Codex's own log.
    public func readings(now: Date = Date()) -> [Reading] {
        let readAt = { (agent: String) in plansReadAt?[agent].map { Date(timeIntervalSince1970: $0) } }
        var out: [Reading] = []
        func add(_ agent: String, _ ls: [UsageGet.Limit]) {
            // "in 4h" counts from when the screen said it, not from now.
            let at = readAt(agent)
            out += ls.map {
                Reading(
                    agent: agent, limit: $0, resetAt: $0.resets.flatMap { ResetTime.parse($0, now: at ?? now) },
                    window: UsageGet.window($0.kind), readAt: at)
            }
        }
        for (agent, ls) in plans ?? [:] where agent != Session.claudeAgent { add(agent, ls) }
        add(Session.claudeAgent, plans?[Session.claudeAgent] ?? claudeLimits ?? [])
        if let latest = codex.first {
            let at = { (seconds: Double?) in seconds.map { Date(timeIntervalSince1970: $0) } },
                read = Date(timeIntervalSince1970: latest.observedAt)
            for (percent, reset, minutes, primary) in [
                (latest.primaryUsedPercent, latest.primaryResetsAt, latest.primaryWindowMinutes, true),
                (latest.secondaryUsedPercent, latest.secondaryResetsAt, latest.secondaryWindowMinutes, false)
            ] {
                guard let percent else { continue }
                let kind = UsageGet.Codex.kind(minutes: minutes, primary: primary)
                out.append(
                    Reading(
                        agent: Session.codexAgent, limit: .init(kind: kind, percent: percent, resets: nil),
                        resetAt: at(reset),
                        window: minutes.map { $0 * 60 } ?? UsageGet.window(kind), readAt: read))
            }
        }
        return out
    }

    /// Returns the readings that still say something about now. It leaves out the ones the sidebar dims, which were
    /// read more than half an hour ago.
    public func fresh(now: Date = Date()) -> [Reading] {
        readings(now: now).filter { $0.readAt.map { now.timeIntervalSince($0) <= 1800 } ?? true }
    }
}
