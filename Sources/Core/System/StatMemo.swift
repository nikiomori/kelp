import Foundation
import os

/// Remembers what was last read from each file, and returns it again while the file's size and last write time stay
/// the same. So a transcript's tail read every few seconds costs only a stat while nothing is written. The stat comes
/// before the read, so a write during a read is read again next time. A file that isn't a plain file (gone, a link) is
/// read every time.
public final class StatMemo<Value: Sendable>: Sendable {
    private let memo = OSAllocatedUnfairLock<[String: (size: off_t, sec: Int, nsec: Int, value: Value)]>(
        initialState: [:])
    private let limit: Int

    /// `limit` is how many files are remembered. Past it, all of them are forgotten, because a host's tails come as new
    /// temporary files.
    public init(limit: Int = 64) { self.limit = limit }

    public func value(_ path: String, _ read: () -> Value) -> Value {
        guard let stat = Artifacts.fileStat(path) else { return read() }
        let size = stat.size, sec = stat.mtime.tv_sec, nsec = stat.mtime.tv_nsec
        if let hit = memo.withLock({ $0[path] }), hit.size == size, hit.sec == sec, hit.nsec == nsec {
            return hit.value
        }
        let value = read()
        memo.withLock { memo in
            if memo.count >= limit { memo.removeAll() }
            memo[path] = (size, sec, nsec, value)
        }
        return value
    }
}
