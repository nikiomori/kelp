import Core
import CoreUsage
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// OpenCode's `stats --json`: what it cost and its requests, the free ones by provider, and which of them went to
/// OpenRouter's free models. A model that costs nothing on a coding plan isn't a free one; noise around the JSON is left
/// out.
@Test(arguments: [
    (
        #"{"cost":1.5,"steps":40,"models":[{"model":{"id":"deepseek-v4.1-flash-free","providerID":"opencode"},"steps":20,"cost":0},{"model":{"id":"z-ai/glm-5.3:free","providerID":"openrouter"},"steps":6,"cost":0},{"model":{"id":"openrouter/free","providerID":"openrouter"},"steps":2,"cost":0},{"model":{"id":"glm-5.2","providerID":"zai-coding-plan"},"steps":9,"cost":0},{"model":{"id":"anthropic/claude-haiku","providerID":"openrouter"},"steps":3,"cost":1.5}]}"#,
        AgentUsage.OpenCodeStats(
            cost: 1.5, requests: 40,
            free: [.init(provider: "OpenCode Zen", requests: 20), .init(provider: "OpenRouter", requests: 8)],
            openRouterFree: 8)
    ),
    (
        "warning: a newer opencode is out\n" + #"{"cost":0,"steps":0,"models":[]}"#,
        AgentUsage.OpenCodeStats(cost: 0, requests: 0, free: [], openRouterFree: 0)
    ),
    ("Error: no server", nil)
])
func openCodeStatsAreRead(printed: String, expected: AgentUsage.OpenCodeStats?) {
    #expect(AgentUsage.parseOpenCodeStats(printed) == expected)
}

/// OpenRouter's free requests are a day's limit of 50, or 1,000 with $10 of credits, full at most. It resets at the
/// next UTC midnight, written as the local time the reset reads back as.
@Test(arguments: [(12, false, 24.0), (12, true, 1.2), (60, false, 100.0)])
func openRoutersFreeDayIsALimit(requests: Int, credits: Bool, percent: Double) throws {
    let now = Date(timeIntervalSince1970: 1_797_580_000)   // 2026-12-18 06:26 UTC
    let limit = AgentUsage.openRouterLimit(requests, credits: credits, now: now)
    #expect(limit.kind == "day" && limit.requests == requests && abs(limit.percent - percent) < 1e-9)
    let resets = try #require(limit.resets)
    #expect(ResetTime.parse(resets, now: now) == AgentUsage.utcDay(now) + 86400)
}

/// The limits carry OpenCode's spend and OpenRouter's free day as last read; a count from before the UTC day began is
/// left out, and the credits setting sets the day's size.
@Test func theLimitsCarryOpenCodesSpendAndOpenRoutersDay() throws {
    let (d, _, _) = try daemon()
    defer { d.stop() }
    let usage = d.agentUsage, now = Date(), spend = UsageGet.Spend(month: 0, today: 0, requests: 329, requestsToday: 12)
    func read(at: Date, lately: Bool = true) -> UsageGet.Result {
        usage.openCode.withLock {   // not due again
            $0 = .init(spend: spend, openRouter: 12, openRouterLately: lately, at: now, readAt: at)
        }
        var result = UsageGet.Result(claude: [], codex: [])
        usage.withOpenCode(&result, now: now)
        return result
    }
    let fresh = read(at: now)
    #expect(fresh.spend == ["opencode": spend] && fresh.plans?["openrouter"]?.first?.percent == 24)
    #expect(fresh.plansReadAt?["openrouter"] == now.timeIntervalSince1970)
    // A new UTC day starts again at 0, and the row goes once OpenRouter's free models haven't been used lately.
    #expect(read(at: AgentUsage.utcDay(now) - 60).plans?["openrouter"]?.first?.percent == 0)
    #expect(read(at: now, lately: false).plans?["openrouter"] == nil)
    _ = try usage.settings.set(SettingKeys.openRouterCredits.key, .bool(true))
    #expect(read(at: now).plans?["openrouter"]?.first?.percent == 1.2)
}
