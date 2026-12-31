import Core
import Foundation

/// Reads what was said in a chat's file from its start to its end, and later on from there. A long chat has gigabytes,
/// most of it pictures and what tools printed, so it is read a piece at a time, each let go before the next: no more of
/// it is in memory than `piece` and its longest line.
/// Limit: what was taken back in a piece read before stays among the words.
public enum ChatWords {
    /// How far a file was read, and the bytes before that: others in their place mean its agent wrote it anew.
    public struct Place: Sendable, Equatable {
        public var end: Int, mark: Data
        public init(end: Int, mark: Data) { (self.end, self.mark) = (end, mark) }
    }
    private static let markBytes = 64

    /// Gives `take` the messages and the answers that came after `place`, in order, with how far that is. `isNew` says
    /// that the file is read from its start. Returns false for one whose lines aren't read as they are
    /// (`ChatLines.plain`): `ChatReadings` reads it whole.
    /// Limit: a line longer than `longest` is left out. Nobody said that much; it is what a tool gave.
    /// `piece`: larger ones are a little faster, but 8 MB of them took ten times the memory of 2 MB.
    public static func read(
        _ file: URL, after place: Place?, piece: Int = 2 << 20, longest: Int = 64 << 20,
        _ take: (_ said: [SessionConversation.Turn], _ place: Place, _ isNew: Bool) throws -> Void
    ) throws -> Bool {
        guard ChatLines.plain(file) else { return false }
        let handle = try FileHandle(forReadingFrom: file)
        defer { handle.closeQuietly() }
        let size = Int(try handle.seekToEnd())
        var isNew = true, at = 0
        if let place, place.end <= size, try mark(handle, before: place.end) == place.mark {
            (isNew, at) = (false, place.end)
        }
        var lines = Data(), rest = Data(), isSkipping = false
        repeat {
            try autoreleasepool {
                try handle.seek(toOffset: UInt64(at))
                var part = try handle.read(upToCount: min(size - at, piece / 4 + 1)) ?? Data()
                guard !part.isEmpty || at == size else { throw CocoaError(.fileReadUnknown) }   // cut short meanwhile
                at += part.count
                if isSkipping, let end = part.firstIndex(of: 10) {
                    (part, isSkipping) = (Data(part[(end + 1)...]), false)
                }
                if !isSkipping { rest += part }
                if let last = rest.lastIndex(of: 10) {
                    lines += ChatTail.withoutPictures(rest[...last])
                    rest = Data(rest[(last + 1)...])
                }
                if rest.count > longest { (rest, isSkipping) = (Data(), true) }
                guard at >= size || lines.count >= piece else { return }
                var chat = ChatReader()
                chat.read(PastedFiles.whole(lines, of: file))
                lines = Data()
                let read = at - rest.count   // a line still being written is read once it is whole
                try take(chat.words, Place(end: read, mark: try mark(handle, before: read)), isNew)
                isNew = false
            }
        } while at < size
        return true
    }

    private static func mark(_ handle: FileHandle, before end: Int) throws -> Data {
        let count = min(end, markBytes)
        try handle.seek(toOffset: UInt64(end - count))
        return try handle.read(upToCount: count) ?? Data()
    }
}
