import Core
import Foundation
import os

/// A Codex chat that began as a copy of another: a fork, or a message edited in a new chat. Its file holds what was
/// said since, and `history_base` in its first line says where the rest ends in the other chat's file.
/// Limit: the other file is looked for where Codex keeps its chats, so an archived chat's part is left out.
enum CodexCopy {
    /// Copies of copies read back, at most.
    private static let most = 50

    /// Puts what the chats before it said in front of `own`, the whole of the file `url`. Reads `count` bytes in all
    /// at most, and says whether that is everything.
    static func read(_ url: URL, own: Data, count: Int) -> (data: Data, whole: Bool) {
        var data = own, first = own
        for _ in 0..<most {
            guard let base = base(of: first), let file = file(base.thread, beside: url) else { break }
            let room = count - data.count
            guard room > 0 else { return (data, false) }
            guard let part = part(of: file, upTo: base.end, last: room) else { break }
            data = part + data
            guard base.end <= room else { return (data, false) }
            first = part
        }
        return (data, true)
    }

    private static func base(of file: Data) -> (thread: String, end: Int)? {
        guard let line = JSONL.object(file[..<(file.firstIndex(of: 10) ?? file.endIndex)]),
            line["type"] as? String == "session_meta",
            let base = (line["payload"] as? [String: Any])?["history_base"] as? [String: Any],
            let thread = base["thread_id"] as? String, let end = base["end_byte_offset"] as? Int, end > 0
        else { return nil }
        return (thread, end)
    }

    /// `sessions/YYYY/MM/DD/rollout-<time>-<thread>.jsonl`. A thread's id begins with the time it was made (UUID v7),
    /// which is its folder's day, give or take one for a Mac that changed its time zone.
    private static func file(_ thread: String, beside url: URL) -> URL? {
        guard UUID(uuidString: thread) != nil,
            let milliseconds = UInt64(thread.filter { $0 != "-" }.prefix(12), radix: 16)
        else { return nil }
        let made = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        let root = (0..<4).reduce(url) { url, _ in url.deletingLastPathComponent() }
        return [0, -1, 1].lazy.compactMap { days in
            let day = Calendar(identifier: .gregorian).dateComponents(
                [.year, .month, .day], from: made.addingTimeInterval(days * 86400))
            let folder = String(format: "%04d/%02d/%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
            return FileManager.default.items(in: root.appendingPathComponent(folder)).first {
                $0.lastPathComponent.hasSuffix("-\(thread).jsonl")
            }
        }
        .first
    }

    /// The last whole lines of the file's first `end` bytes, `count` of them at most.
    private static func part(of file: URL, upTo end: Int, last count: Int) -> Data? {
        let from = max(0, end - count)
        let read = Logger.kelp("agents").attempt("reading the chat a Codex chat is a copy of") { () throws -> Data in
            let handle = try FileHandle(forReadingFrom: file)
            defer { handle.closeQuietly() }
            try handle.seek(toOffset: UInt64(from))
            return try handle.read(upToCount: end - from) ?? Data()
        }
        guard from > 0, let read else { return read }
        return read.firstIndex(of: 10).map { read[($0 + 1)...] } ?? Data()
    }
}
