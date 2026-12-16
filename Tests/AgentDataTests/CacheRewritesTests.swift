import Foundation
import Testing

@testable import AgentData

/// A second reply in a conversation: how long after the first it came, what it wrote to the cache and read from it,
/// whether the cache lasts an hour, whether it was yesterday, and how many rewrites it makes.
struct RewriteCase: Sendable, CustomTestStringConvertible {
    var name: String, minutes: Double, wrote = 150_000, read = 0, hour = false, yesterday = false, count: Int
    var testDescription: String { name }
}

/// A reply after a break longer than the cache kept the conversation, which wrote most of its prompt again, counts as
/// a rewrite; a short break, a small prompt, a reply that mostly read the cache, or another day doesn't.
@Test(arguments: [
    RewriteCase(name: "short break", minutes: 3, count: 0),
    RewriteCase(name: "break past five minutes", minutes: 20, count: 1),
    RewriteCase(name: "an hour's cache, half an hour away", minutes: 30, hour: true, count: 0),
    RewriteCase(name: "an hour's cache, past the hour", minutes: 70, hour: true, count: 1),
    RewriteCase(name: "small prompt", minutes: 20, wrote: 8_000, count: 0),
    RewriteCase(name: "mostly read from the cache", minutes: 20, wrote: 30_000, read: 120_000, count: 0),
    RewriteCase(name: "yesterday", minutes: 20, yesterday: true, count: 0)
])
func repliesAfterABreakWriteTheContextAgain(_ row: RewriteCase) throws {
    let calendar = Calendar.current
    let now = try #require(calendar.date(bySettingHour: 15, minute: 0, second: 0, of: Date()))
    let first = now.addingTimeInterval(-3 * 3600 - (row.yesterday ? 86400 : 0))
    let kind = row.hour ? "ephemeral_1h_input_tokens" : "ephemeral_5m_input_tokens"
    func reply(_ id: String, at: Date, wrote: Int, read: Int) -> String {
        let stamp = ISO8601DateFormatter().string(from: at)
        return """
            {"type":"assistant","timestamp":"\(stamp)","message":{"id":"\(id)","usage":{"input_tokens":3,\
            "cache_creation_input_tokens":\(wrote),"cache_read_input_tokens":\(read),\
            "cache_creation":{"\(kind)":\(wrote)}}}}
            """
    }
    let second = first.addingTimeInterval(row.minutes * 60)
    let lines = [
        reply("m1", at: first, wrote: 140_000, read: 0),
        reply("m2", at: second, wrote: row.wrote, read: row.read),
        reply("m2", at: second.addingTimeInterval(1), wrote: row.wrote, read: row.read),   // the same reply's next block
        #"{"type":"assistant","isSidechain":true,"message":{"usage":{"cache_creation_input_tokens":90000}}}"#
    ]
    let found = ClaudeContext.rewrites(Data(lines.joined(separator: "\n").utf8), now: now, calendar: calendar)
    #expect((found?.times.count ?? 0) == row.count)
    #expect((found?.tokens ?? 0) == (row.count > 0 ? row.wrote : 0))
}
