import Agents
import Core
import Foundation
import Testing

/// `omp usage --json` with a ChatGPT login: its 5-hour and weekly windows read as Codex's do; Spark's own window and
/// the credits cap aren't plan limits Codex shows, and a line omp wrote to stderr doesn't spoil the JSON.
@Test func ompsChatGPTUsageParses() {
    func limit(_ id: String, _ used: Double, _ unit: String = "percent", minutes: Int? = nil, resets: Int? = nil)
        -> String
    {
        let window = [minutes.map { #""durationMs": \#($0 * 60000)"# }, resets.map { #""resetsAt": \#($0)"# }]
        return #"{"id": "\#(id)", "window": {\#(window.compactMap { $0 }.joined(separator: ", "))}, "#
            + #""amount": {"used": \#(used), "unit": "\#(unit)"}}"#
    }
    let limits = [
        limit("openai-codex:primary", 42, minutes: 300, resets: 1_796_326_800_000),
        limit("openai-codex:secondary", 13.5, minutes: 10080, resets: 1_796_792_400_000),
        limit("openai-codex:spark:primary", 90, minutes: 300), limit("openai-codex:spend-cap", 7, "credits")
    ]
    let printed = """
        {
          "generatedAt": 1796298613169,
          "reports": [{"provider": "openai-codex", "limits": [\(limits.joined(separator: ", "))]}],
          "accountsWithoutUsage": []
        }
        warning: a newer omp is out
        """
    #expect(
        LimitScreens.parseOmpUsage(printed, timeZone: .gmt) == [
            .init(kind: "session", percent: 42, resets: "Dec 3 at 7:40pm"),
            .init(kind: "week", percent: 13.5, resets: "Dec 9 at 5:00am")
        ])
    // Without a window's length the primary is the 5-hour one and the secondary the week, as Codex's are.
    #expect(
        LimitScreens.parseOmpUsage(#"{"reports": [{"limits": [\#(limit("openai-codex:secondary", 1))]}]}"#)
            == [.init(kind: "week", percent: 1, resets: nil)])
    #expect(LimitScreens.parseOmpUsage(#"{"reports": [], "accountsWithoutUsage": []}"#).isEmpty)   // no ChatGPT login
    #expect(LimitScreens.parseOmpUsage("No usage data.").isEmpty)
}

/// A run of spaces after Codex's "try again at" was read again from each of them, looking for the date: 3,000 took 5 s.
@Test func aRunOfSpacesInCodexsLimitTakesNoTime() {
    let said = "You've hit your usage limit. Try again at" + String(repeating: " ", count: 3_000)
    let took = ContinuousClock().measure {
        #expect(LimitScreens.parseCodexLimitHit(said + "x") == .init(kind: "usage", percent: 100, resets: nil))
        #expect(LimitScreens.parseCodexLimitHit(said + "Oct 30.")?.resets == "Oct 30")
    }
    #expect(took < .seconds(2))
}

/// `agy usage --json` (agy 1.5.22 on) has a bucket per window, so a 5-hour one is no longer read as a week, and what
/// remains is returned as used.
@Test func antigravitysJSONUsageParses() {
    let json = #"""
        {"conversation_id": "c", "status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
          {"name": "Gemini Models", "buckets": [
            {"window": "weekly", "remaining_fraction": 0.8825, "reset_time": "2026-10-30T21:42:00Z"},
            {"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.5}]},
          {"name": "Claude and GPT models", "buckets": [{"window": "weekly", "remaining_fraction": 1}]}
        ]}}}
        """#
    #expect(
        LimitScreens.parseAntigravityUsage(json, timeZone: .gmt)
            == [
                .init(kind: "Gemini week", percent: 11.75, resets: "Oct 30 at 9:42pm"),
                .init(kind: "Gemini 5h", percent: 50, resets: nil),
                .init(kind: "Claude week", percent: 0, resets: nil)
            ])
    #expect(LimitScreens.parseAntigravityUsage(#"{"status": "ERROR"}"#).isEmpty)
}
