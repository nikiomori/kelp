import Foundation
import TestSupport
import Testing

@testable import AgentData

private func limitsLine(_ at: String, _ used: Int) -> String {
    #"{"timestamp":"\#(at)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":\#(used),"window_minutes":300}}}}"#
        + "\n"
}

/// A rollout's newest limits come from its end; past a megabyte of other lines, from further back. Written to again,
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
    var state = UsageIndex.FileState(offset: 0, born: 0)
    let left = autoreleasedBytes { UsageIndex.read(file, into: &state) }
    #expect(state.offset == UInt64(line.utf8.count * 200_000))
    #expect(left < 16 << 20)
}

/// A line of a call in Claude Code's log, with what its tool was given and `size` bytes of words.
private func call(_ id: String, at time: Double?, output: Int, given: String = "", size: Int = 0) -> String {
    let stamp = time.map { #","timestamp":"\#(Date(timeIntervalSince1970: $0).ISO8601Format())""# } ?? ""
    let content = #"[{"type":"tool_use","input":{\#(given)}},{"text":"\#(String(repeating: "x", count: size))"}]"#
    return #"{"message":{"id":"\#(id)","model":"claude-opus-5-5","content":\#(content),"usage":{"input_tokens":1,"#
        + #""output_tokens":\#(output)}},"type":"assistant"\#(stamp)}"#
}

/// The time of line `n` of the made-up log, which is some lines away from its place.
private func when(_ n: Int) -> Double { 1_796_000_000 + Double(n * 10 + (n * 3 % 7 - 3) * 9) }

/// A made-up chat's log. A call has up to three lines, between those of others, each with other numbers. Some calls
/// have no time, one shows the time its tool was given, and the last line is still being written.
private let madeUpLog: Data = {
    let lines = (0..<300).map { n in
        let given = n == 150 ? #""timestamp":"2001-01-01T00:00:00Z""# : ""
        let line = call(
            "m\((n + n * 7 % 5) / 3)", at: n % 11 == 5 ? nil : when(n), output: n + 1, given: given, size: n * 37 % 800)
        return n % 17 == 3 ? line + "\n\n" + #"{"type":"summary"}"# + "\nnot JSON" : line
    }
    return Data((lines + [String(call("last", at: when(300), output: 1).dropLast())]).joined(separator: "\n").utf8)
}()

/// The lines come last first and whole, however the pieces cut them, and no more is held than a piece, or than the
/// longest line needs.
@Test(arguments: [1, 50, 700, 4096, 1 << 20])
func aLogsLinesComeFromItsEnd(piece: Int) throws {
    let file = tmp().appendingPathComponent("chat.jsonl"), lines = JSONL.lines(madeUpLog)
    try madeUpLog.write(to: file)
    var read: [Data] = [], held = 0
    JSONL.linesFromEnd(file, piece: piece) { line in
        read.append(line)
        held = max(held, line.endIndex)   // a line is a slice of the piece it came in
        return read.count < 250
    }
    #expect(read == Array(lines.reversed().prefix(250)))
    #expect(held <= max(piece, 2 * (lines.map(\.count).max() ?? 0) + 4))
}

/// A log may change while it is read: what is added waits for the next reading, another file put in its place isn't
/// read, and of one cut short the lines left are.
@Test func aLogMayChangeWhileItIsRead() throws {
    let lines = (0..<100).map { #"{"line":\#($0)}"# }, backwards = Array(lines.reversed())
    let file = tmp().appendingPathComponent("chat.jsonl")
    func read(while change: () throws -> Void) throws -> [String] {
        try Data(lines.joined(separator: "\n").utf8).write(to: file)
        var read: [String] = [], changed: Result<Void, any Error>?
        JSONL.linesFromEnd(file, piece: 64) { line in
            changed = changed ?? Result(catching: change)
            read.append(String(decoding: line, as: UTF8.self))
            return read.count < 1000
        }
        try #require(changed).get()
        return read
    }
    let grown = try read {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("\n{}\n".utf8))
        try handle.close()
    }
    #expect(grown == backwards)
    #expect(try read { try Data("{}\n".utf8).write(to: file, options: .atomic) } == backwards)
    let cut = try read { #expect(truncate(file.path, 200) == 0) }
    #expect(cut.count < 30 && cut.suffix(17) == backwards.suffix(17))   // the 17 lines whole in its first 200 bytes
}

/// What a whole reading of `log` finds was spent between two times: the first line of each call there counts.
private func whole(_ log: Data, from: Double, to: Double) -> (calls: Int, tokens: TokenCounts, cost: Double) {
    var seen = Set<String>(), calls = 0, tokens = TokenCounts(), cost = 0.0
    for line in log.split(separator: 0x0A) {
        guard let call = UsageIndex.entry(Data(line)), call.time >= from, call.time <= to else { continue }
        if let id = call.id, !seen.insert(id).inserted { continue }
        calls += 1
        tokens.add(call.tokens)
        cost += call.cost ?? 0
    }
    return (calls, tokens, cost)
}

/// Read from its end in pieces of any size, a log says a chat spent what a whole reading says, and the calls made just
/// at the two times count.
@Test(arguments: [1, 50, 700, 4096, 1 << 20])
func whatAChatSpentIsTheSameReadFromTheEnd(piece: Int) throws {
    let file = tmp().appendingPathComponent("chat.jsonl")
    try madeUpLog.write(to: file)
    for (from, to) in [(0, .infinity), (when(100), when(197)), (when(270), .infinity), (0, when(0) - 100)] {
        let spent = ClaudeUsage.spent(transcript: file, from: from, to: to, piece: piece)
        #expect(spent == whole(madeUpLog, from: from, to: to), "from \(from) to \(to)")
        #expect(spent.calls > 0)
    }
}

/// A long log isn't read to its start. Only a whole reading finds this one's first call, which is of the time asked
/// for: the older calls after it fill more than `olderStretch`. The shorter runs of older calls after those don't end
/// the reading, not even two of them together.
@Test(arguments: [64 << 10, 4 << 20, 64 << 20])
func aLongLogIsReadBackOnlyToWhatIsAskedFor(piece: Int) throws {
    let size = 64 << 10, stretch = ClaudeUsage.olderStretch / size
    func older(_ count: Int) -> [String] { (0..<count).map { call("o\($0)", at: 10, output: 1, size: size) } }
    var lines = [call("first", at: 100, output: 1000)] + older(stretch + 2)
    lines += [call("second", at: 100, output: 100)] + older(10)
    lines += [call("third", at: 100, output: 10)] + older(stretch - 2)
    lines += [call("fourth", at: 100, output: 2), call("later", at: 200, output: 1)]
    let file = tmp().appendingPathComponent("chat.jsonl")
    try Data(lines.joined(separator: "\n").utf8).write(to: file)
    let spent = ClaudeUsage.spent(transcript: file, from: 50, to: 150, piece: piece)
    #expect(spent.calls == 3 && spent.tokens.output == 112)
}

/// Reading a log from its end keeps nothing of what each line made once the line's piece is done.
@Test func aLogReadFromItsEndKeepsNothingOfItsPieces() throws {
    let file = tmp().appendingPathComponent("chat.jsonl")
    try String(repeating: call("one", at: 100, output: 1) + "\n", count: 40_000)
        .write(to: file, atomically: false, encoding: .utf8)
    let left = autoreleasedBytes { #expect(ClaudeUsage.spent(transcript: file, from: 50, to: 150).calls == 1) }
    #expect(left < 4 << 20)
}
