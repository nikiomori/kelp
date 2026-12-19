import Foundation
import TestSupport
import Testing

@testable import AgentData

private func limitsLine(_ at: String, _ used: Int) -> String {
    #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":\#(used),"window_minutes":300}}}}"#
        + "\n"
}

/// A rollout's newest limits come from its end; past a megabyte of other lines, from the whole file. Written to again,
/// it's read again (that an unchanged file isn't is `StatMemo`'s, in StatMemoTests).
@Test func aRolloutsLimitsAreReadFromItsEndAndAgainOnceItGrew() throws {
    let file = tmp().appendingPathComponent("rollout-2026-11-01T00-00-00-x.jsonl")
    let filler = String(
        repeating: #"{"type":"response_item","payload":{"type":"message","role":"assistant"}}"# + "\n", count: 20_000)
    try (limitsLine("2026-11-01T00:00:00.000Z", 10) + filler).write(to: file, atomically: false, encoding: .utf8)
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0 > 1 << 20)
    #expect(CodexUsage.latest(in: file)?.primaryUsedPercent == 10)
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(limitsLine("2026-11-01T01:00:00.000Z", 20).utf8))
    try handle.close()
    #expect(CodexUsage.latest(in: file)?.primaryUsedPercent == 20)
}

/// The index forgets files gone, or last written before the furthest any read goes back: no read would look at them.
@Test func theUsageIndexForgetsFilesNoReadReaches() throws {
    let dir = tmp(), old = dir.appendingPathComponent("old.jsonl"), new = dir.appendingPathComponent("new.jsonl")
    for file in [old, new] { try "{}\n".write(to: file, atomically: false, encoding: .utf8) }
    try FileManager.default.setAttributes(
        [.modificationDate: Date().addingTimeInterval(-UsageIndex.horizon - 86400)], ofItemAtPath: old.path)
    var known: [String: UsageIndex.FileState] = [
        old.path: .init(offset: 3, born: 0), new.path: .init(offset: 3, born: 0),
        dir.appendingPathComponent("gone.jsonl").path: .init(offset: 3, born: 0)
    ]
    UsageIndex.forget(&known, before: Date().addingTimeInterval(-UsageIndex.horizon))
    #expect(Array(known.keys) == [new.path])
}

/// A file read to its end and untouched for a day drops the ids that join a response split across two reads; a file
/// still being written, or with lines not read yet, keeps them.
@Test(arguments: [
    (daysAgo: 2.0, unread: 0, keeps: false), (daysAgo: 0.0, unread: 0, keeps: true),
    (daysAgo: 2.0, unread: 3, keeps: true)
])
func aSettledFileKeepsNoRecentIds(daysAgo: Double, unread: Int, keeps: Bool) throws {
    let file = tmp().appendingPathComponent("chat.jsonl")
    try "{}\n".write(to: file, atomically: false, encoding: .utf8)
    try FileManager.default.setAttributes(
        [.modificationDate: Date().addingTimeInterval(-daysAgo * 86400 - 60)], ofItemAtPath: file.path)
    var known = [file.path: UsageIndex.FileState(offset: UInt64(3 - unread), born: 0, recent: ["msg_1:req_1"])]
    UsageIndex.forget(&known, before: Date().addingTimeInterval(-UsageIndex.horizon))
    #expect((known[file.path]?.recent != nil) == keeps)
}

/// Indexing a long transcript holds about one 8 MB piece at a time, not every line it parsed: a cold Usage read of a
/// year of chats went to 600 MB before each piece got its own autorelease pool.
@Test func aLongTranscriptIsIndexedWithoutKeepingWhatEachLineMade() throws {
    let file = tmp().appendingPathComponent("chat.jsonl")
    let line =
        #"{"type":"assistant","timestamp":"2026-12-01T00:00:00.000Z","cwd":"/p","requestId":"r","#
        + #""message":{"id":"m","model":"claude-x","usage":{"input_tokens":1,"output_tokens":2}}}"# + "\n"
    try String(repeating: line, count: 200_000).write(to: file, atomically: false, encoding: .utf8)
    func inUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }
    var state = UsageIndex.FileState(offset: 0, born: 0)
    let before = inUse()
    UsageIndex.read(file, into: &state)
    #expect(state.offset == UInt64(line.utf8.count * 200_000))
    #expect(inUse() - before < 16 << 20)
}
