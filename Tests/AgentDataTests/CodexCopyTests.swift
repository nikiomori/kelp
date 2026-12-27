import Core
import Foundation
import Testing

@testable import AgentData

private let first = "01a2aa0e-4919-7d91-a9a4-e6fee5d70297", second = "01a2aa0e-49d8-7133-a462-2432eb9db3cb"
private let third = "01a2aa0e-49f2-72f0-9774-737350d7e13a"

private func line(_ type: String, _ payload: String) -> String { #"{"type":"\#(type)","payload":{\#(payload)}}"# }
private func said(_ role: String, _ kind: String, _ text: String) -> String {
    line("response_item", #""type":"message","role":"\#(role)","content":[{"type":"\#(kind)","text":"\#(text)"}]"#)
}
private func turn(_ id: String, _ asked: String) -> String {
    [
        line("event_msg", #""type":"task_started","turn_id":"\#(id)""#), said("user", "input_text", asked),
        said("assistant", "output_text", asked + " done"),
        line("event_msg", #""type":"task_complete","turn_id":"\#(id)""#)
    ].joined(separator: "\n") + "\n"
}
private func head(_ thread: String, base: (thread: String, end: Int)? = nil) -> String {
    let base = base.map { #","history_base":{"thread_id":"\#($0.thread)","end_byte_offset":\#($0.end)}"# } ?? ""
    return #"{"type":"session_meta","payload":{"id":"\#(thread)"\#(base)}}"# + "\n"
}

/// A chat, a copy of it cut after its second turn, and a copy of that cut after its own turn, as Codex writes them.
private func chats(without gone: String? = nil) throws -> [String: URL] {
    let made = Date(timeIntervalSince1970: Double(try #require(UInt64("01a2aa0e4919", radix: 16))) / 1000)
    let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: made)
    let folder = try chatScratch(
        String(
            format: "sessions/%04d/%02d/%02d/x", try #require(day.year), try #require(day.month), try #require(day.day))
    ).deletingLastPathComponent()
    let kept = head(first) + turn("t1", "one") + turn("t2", "two")
    let copy = head(second, base: (first, kept.utf8.count)) + turn("u1", "three again")
    let files = [
        first: kept + turn("t3", "three"), second: copy + turn("u2", "four"),
        third: head(third, base: (second, copy.utf8.count)) + turn("v1", "four again")
    ]
    var urls: [String: URL] = [:]
    for (thread, text) in files {
        let url = folder.appendingPathComponent("rollout-2026-12-25T00-00-00-\(thread).jsonl")
        if thread != gone { try text.write(to: url, atomically: true, encoding: .utf8) }
        urls[thread] = url
    }
    return urls
}
private func asked(_ url: URL?) throws -> [String] {
    ConversationTurns.last(in: try #require(url)).filter { $0.role == .user }.map(\.text)
}

/// A copy shows what was said before it began, and nothing the chat it came from said after.
@Test func aCodexCopyShowsWhatWasSaidBeforeIt() throws {
    let files = try chats()
    #expect(try asked(files[first]) == ["one", "two", "three"])
    #expect(try asked(files[second]) == ["one", "two", "three again", "four"])
    #expect(try asked(files[third]) == ["one", "two", "three again", "four again"])
    #expect(ForkPoints.codex(try #require(files[third])).map(\.id) == ["u1", "t2", "t1"])
}

/// A read of less than everything ends the same way, and says there is more.
@Test func aCodexCopyIsReadFromItsEnd() throws {
    let url = try #require(try chats()[third])
    let all = try #require(ChatLines.read(url, count: 1 << 20)), own = try Data(contentsOf: url).count
    #expect(all.whole)
    for count in [own / 2, own + 1, own + 300, all.data.count - 1] {
        let read = try #require(ChatLines.read(url, count: count))
        #expect(!read.whole && read.data.count <= count && all.data.suffix(read.data.count) == read.data, "\(count)")
    }
}

/// What was said before the copy stays as the copy grows, also while a call in it waits.
@Test func aCodexCopyReadOnKeepsWhatWasSaidBeforeIt() throws {
    let url = try #require(try chats()[third]), readings = ChatReadings()
    func read() -> [String]? {
        readings.chat(in: url, limit: 1 << 20)?.turns.filter { $0.role == .user }.map(\.text)
    }
    for more in [#""type":"function_call","name":"shell","call_id":"c","arguments":"{}""#, #""type":"reasoning""#] {
        let file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
        try file.write(contentsOf: Data((line("response_item", more) + "\n").utf8))
        try file.close()
        #expect(read() == ["one", "two", "three again", "four again"])
    }
}

/// The file of the chat it came from is gone: the copy's own words still show.
@Test func aCodexCopyOfAChatThatIsGoneShowsItsOwnWords() throws {
    #expect(try asked(try chats(without: first)[second]) == ["three again", "four"])
}
