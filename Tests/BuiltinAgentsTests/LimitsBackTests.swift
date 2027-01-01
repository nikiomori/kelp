import Core
import CoreUsage
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents

private let now = Date(timeIntervalSince1970: 1_797_000_000)

/// Readings as the sidebar has them: `percent` of `agent`'s weekly limit, resetting `resets` after `readAt`.
private func usage(_ agent: String, _ percent: Double, resets: String = "in 4h", readAt: Date = now)
    -> [UsageGet.Result.Reading]
{
    UsageGet.Result(
        claude: [], codex: [], plans: [agent: [.init(kind: "week", percent: percent, resets: resets)]],
        plansReadAt: [agent: readAt.timeIntervalSince1970]
    ).fresh(now: readAt)
}

/// A limit is followed once it reaches the alert level, once per window: a higher reading in the same window only
/// raises what it reached, and the next window is a reset to wait for again. With alerts off nothing is followed.
@Test func aLimitPastTheAlertLevelIsFollowedToItsReset() {
    var backs = LimitsBack()
    #expect(backs.update(usage("grok", 70), alertAt: 80, now: now).isEmpty)
    #expect(backs.update(usage("grok", 85), alertAt: 80, now: now) == ["grok|week"])
    // A screen's "in 4h" read 3 minutes later still ends the same window.
    #expect(backs.update(usage("grok", 92, readAt: now + 180), alertAt: 80, now: now + 180).isEmpty)
    #expect(backs.highs["grok|week"]?.percent == 92 && backs.highs["grok|week"]?.until == now + 4 * 3600)
    #expect(backs.update(usage("grok", 81, resets: "in 7d"), alertAt: 80, now: now) == ["grok|week"])
    #expect(backs.end("grok|week")?.percent == 81 && backs.highs.isEmpty)
    _ = backs.update(usage("grok", 85), alertAt: 80, now: now)
    #expect(backs.update(usage("grok", 85), alertAt: nil, now: now).isEmpty && backs.highs.isEmpty)
}

private func high(_ agent: String, _ kind: String, _ percent: Double, _ requests: Int? = nil) -> LimitsBack.High {
    LimitsBack.High(
        agent: agent, kind: kind, percent: percent, requests: requests, until: now, window: UsageGet.window(kind))
}

/// The notification says what the limit reached and when it resets next; OpenRouter's day counts its free requests.
@Test(arguments: [
    (high("grok", "week", 92), false, "Grok · Week is back", "It reached 92%. Resets again "),
    (high("antigravity", "Gemini 5h", 50), false, "Grok · Gemini 5h is back", "It reached 50%."),
    (high("openrouter", "day", 96, 48), false, "Grok · Day is back", "50 free requests again. It reached 48 of 50."),
    (
        high("openrouter", "day", 60, 600), true, "Grok · Day is back",
        "1,000 free requests again. It reached 600 of 1,000."
    )
])
func aLimitBackSaysWhatItReached(high: LimitsBack.High, credits: Bool, title: String, body: String) {
    let words = LimitsBack.words(high, name: "Grok", credits: credits)
    let next = high.window.map { ResetTime.shown(now + $0, now: now) + "." } ?? ""
    #expect(words.title == title && words.body == body + (body.hasSuffix("again ") ? next : ""))
}
