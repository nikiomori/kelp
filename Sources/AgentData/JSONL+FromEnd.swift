import Core
import Foundation

extension JSONL {
    /// Hands `next` the file's lines, the last one first, until it returns false. The file is read from its end,
    /// `piece` bytes at a time, because a log can be gigabytes and mostly its last lines are wanted. What is written
    /// to it meanwhile waits for the next reading.
    static func linesFromEnd(_ url: URL, piece: Int = 4 << 20, _ next: (Data) -> Bool) {
        _ = probe("reading", url.path) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { handle.closeQuietly() }
            var end = Int(try handle.seekToEnd()), count = piece, goesOn = true
            while goesOn, end > 0 {
                // A pool per piece: what reading and parsing leave autoreleased otherwise stays until the last one.
                try autoreleasepool {
                    let start = max(0, end - count)
                    try handle.seek(toOffset: UInt64(start))
                    let data = try handle.read(upToCount: end - start) ?? Data()
                    // The piece's first line began before it, so that line is read with the piece before. A piece with
                    // no other line is read again, longer: the line is longer than it, or the file was cut meanwhile.
                    guard let first = start == 0 ? 0 : data.dropLast().firstIndex(of: 10).map({ $0 + 1 }) else {
                        count *= 2
                        return
                    }
                    (end, count) = (start + first, piece)
                    goesOn = lines(data[first...]).reversed().allSatisfy(next)
                }
            }
        }
    }
}
