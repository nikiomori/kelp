import Core
import Foundation
import os

/// A chat's file, read on as its agent writes to it. One look at a long chat reads tens of megabytes, and the chat view
/// looks several times a second, so what was read once isn't read again.
struct ChatReading: Sendable {
    /// `kept` has read everything before `end`. `chat` has read what comes after it as well: a call nothing came of
    /// yet, or a line still being written, which are read again next time.
    private var kept = ChatReader(), end: Int
    var chat = ChatReader()
    /// The bytes before `end`. Others in their place mean the agent wrote its file anew.
    private var mark = Data()
    /// Whether the file has more before what was read, and how much was wanted of it.
    private var cut: Bool, limit: Int
    private let url: URL

    private static let markBytes = 64
    /// The most read again for the sake of a call that nothing comes of.
    private static let mostWaiting = 1 << 20

    /// Reads the end of `url`: enough for `limit` bytes of what was said, but no more than 64 MB for each 64 KB of
    /// them. With what was read of it `before`, only what is new.
    static func read(_ url: URL, limit: Int, after before: ChatReading? = nil) -> ChatReading? {
        probe("reading", url.path) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { handle.closeQuietly() }
            let size = Int(try handle.seekToEnd())
            if var on = before, on.limit >= limit || !on.cut, try on.stands(in: handle, size) {
                try on.readOn(handle, to: size)
                return on
            }
            let most = ChatTail.most * max(1, limit / (64 << 10))
            var back = limit * 16
            while true {
                let reading = try ChatReading(url, handle, last: back, of: size, limit: limit)
                if !reading.cut || back >= most || reading.chat.said >= limit { return reading }
                back = min(back * 4, most)
            }
        }
    }

    private init(_ url: URL, _ handle: FileHandle, last back: Int, of size: Int, limit: Int) throws {
        (end, cut, self.limit, self.url) = (max(0, size - back), size > back, limit, url)
        if cut {   // from the first line that is whole
            var (lines, rest) = try Self.lines(of: handle, from: end, to: size)
            lines = lines.firstIndex(of: 10).map { Data(lines[($0 + 1)...]) } ?? Data()
            read(lines, rest, to: size)
        } else {
            let (lines, rest) = try Self.lines(of: handle, from: 0, to: size)
            if UsageFormat.codex.reads(url) {
                let copy = CodexCopy.read(url, own: lines, count: back)
                // The chats before it don't change, and `end` is a place in this file.
                kept.read(ChatTail.withoutPictures(copy.data.dropLast(lines.count)))
                cut = !copy.whole
            }
            read(lines, rest, to: size)
        }
        try note(handle)
    }

    private func stands(in handle: FileHandle, _ size: Int) throws -> Bool {
        guard size >= end else { return false }
        try handle.seek(toOffset: UInt64(end - mark.count))
        return try handle.read(upToCount: mark.count) ?? Data() == mark
    }

    private mutating func readOn(_ handle: FileHandle, to size: Int) throws {
        let (lines, rest) = try Self.lines(of: handle, from: end, to: size)
        read(lines, rest, to: size)
        try note(handle)
    }

    private mutating func read(_ lines: Data, _ rest: Data, to size: Int) {
        chat = kept
        chat.read(PastedFiles.whole(lines, of: url))
        if !chat.waits || lines.count > Self.mostWaiting { (kept, end) = (chat, size - rest.count) }
        if !rest.isEmpty { chat.read(rest + [10]) }
    }

    private mutating func note(_ handle: FileHandle) throws {
        let count = min(end, Self.markBytes)
        try handle.seek(toOffset: UInt64(end - count))
        mark = try handle.read(upToCount: count) ?? Data()
    }

    /// The whole lines between two places of the file, without their pictures, and what is there of the one after.
    private static func lines(of handle: FileHandle, from: Int, to: Int) throws -> (Data, Data) {
        var lines = Data(), rest = Data(), left = to - from
        try handle.seek(toOffset: UInt64(from))
        while left > 0, let part = try handle.read(upToCount: min(left, 8 << 20)), !part.isEmpty {
            left -= part.count
            rest += part
            guard let last = rest.lastIndex(of: 10) else { continue }
            lines += ChatTail.withoutPictures(rest[...last])
            rest = Data(rest[(last + 1)...])
        }
        return (lines, rest)
    }

    func conversation(
        limit: Int, page: (SessionHook.PageTouch) -> SessionConversation.Page?
    ) -> SessionConversation.Conversation {
        chat.conversation(cut: cut, limit: limit, page: page)
    }
}

/// The chats someone looks at, each read on as it grows.
public final class ChatReadings: Sendable {
    private let kept = OSAllocatedUnfairLock<[(file: URL, reading: ChatReading)]>(initialState: [])
    /// The most chats kept, the last ones looked at.
    private static let most = 8

    public init() {}

    /// The end of the chat in `file`, up to `limit` bytes of what was said. nil when there is no such file.
    public func chat(
        in file: URL, limit: Int, page: (SessionHook.PageTouch) -> SessionConversation.Page? = { _ in nil }
    ) -> SessionConversation.Conversation? {
        guard ChatLines.plain(file) else {
            return ChatTail.read(file, count: limit * 16).map {
                ConversationTurns.chat(inTail: $0.data, cut: $0.cut, limit: limit, page: page)
            }
        }
        let before = kept.withLock { $0.first { $0.file == file }?.reading }
        guard let reading = ChatReading.read(file, limit: limit, after: before) else { return nil }
        kept.withLock { kept in
            kept.removeAll { $0.file == file }
            kept = kept.suffix(Self.most - 1) + [(file, reading)]
        }
        return reading.conversation(limit: limit, page: page)
    }
}
