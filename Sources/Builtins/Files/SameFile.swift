import Foundation

/// Puts the unsaved edits of a buffer together with a version that someone else saved, by lines, from the text both
/// started from. Lines that only one side changed come in as they are. Lines that both changed become a piece the user
/// settles in the text: both versions, between marker lines like git's (`MergeConflict`, `ConflictBar`).
enum SameFile {
    /// One replacement in the buffer, in UTF-16.
    struct Edit: Equatable, Sendable {
        let range: NSRange, text: String
    }

    /// The edits, top to bottom, that bring `disk` into `mine`. Both came from `base`. Pieces still open in `mine` stay
    /// open, with the lines `disk` has there now. `agent` is who saved `disk`, for the pieces' last line.
    /// Limit: a line of exactly seven "=" inside a piece reads as its middle, as in git's own conflicts.
    static func merge(base: String, mine: String, disk: String, agent: String?) -> [Edit] {
        let buffer = Buffer(mine), baseLines = lines(base as NSString), diskLines = lines(disk as NSString)
        var ids: [NSString: Int] = [:]
        // Numbers compare fast, and NSString tells apart what Swift's == calls equal (é as one character or two).
        func numbered(_ lines: [String]) -> [Int] {
            lines.map { line in
                let key = line as NSString
                if let id = ids[key] { return id }
                ids[key] = ids.count
                return ids.count - 1
            }
        }
        let from = numbered(baseLines)
        let ours = hunks(from: from, to: numbered(buffer.lines.map(buffer.text)))
        let theirs = hunks(from: from, to: numbered(diskLines))
        let open = buffer.open.map { (base: inBase($0.lines, through: ours), piece: $0) }

        var edits: [Edit] = [], ourShift = 0, theirShift = 0
        for base in clusters(ours.map(\.base) + theirs.map(\.base) + open.map(\.base)) {
            func side(_ hunks: [Hunk], _ shift: inout Int) -> (lines: Range<Int>, changed: Bool) {
                let own = hunks.filter { within($0.base, base) }
                let start = base.lowerBound + shift
                shift += own.reduce(0) { $0 + $1.new.count - $1.base.count }
                return (start..<base.upperBound + shift, !own.isEmpty)
            }
            let our = side(ours, &ourShift), their = side(theirs, &theirShift)
            let pieces = open.filter { within($0.base, base) }.map(\.piece)
            guard their.changed else { continue }
            let disk = diskLines[their.lines].joined(), kept = buffer.kept(our.lines, pieces)
            let settled = (pieces.isEmpty && !our.changed) || FileSync.same(kept, disk)
            let text = settled ? disk : MergeConflict.piece(mine: kept, disk: disk, agent: agent)
            let range = buffer.range(our.lines, pieces)
            if !FileSync.same(buffer.string.substring(with: range), text) {
                edits.append(Edit(range: range, text: text))
            }
        }
        return edits
    }

    /// The buffer's lines, with only the disk's side of each open piece, so it compares with the version on disk that
    /// the piece was made from.
    private struct Buffer {
        struct Piece {
            let lines: Range<Int>, conflict: MergeConflict
        }
        let string: NSString
        var lines: [NSRange] = [], open: [Piece] = []

        init(_ text: String) {
            string = text as NSString
            var at = 0
            for conflict in MergeConflict.all(in: text) where conflict.unsaved {
                lines += SameFile.ranges(string, NSRange(location: at, length: conflict.whole.location - at))
                let start = lines.count
                lines += SameFile.ranges(string, conflict.incoming)
                open.append(Piece(lines: start..<lines.count, conflict: conflict))
                at = NSMaxRange(conflict.whole)
            }
            lines += SameFile.ranges(string, NSRange(location: at, length: string.length - at))
        }

        func text(_ range: NSRange) -> String { string.substring(with: range) }

        /// The user's text of `range`, with their side of the open pieces in it.
        func kept(_ range: Range<Int>, _ pieces: [Piece]) -> String {
            var out = "", at = range.lowerBound
            for piece in pieces {
                out += lines[at..<max(at, piece.lines.lowerBound)].map(text).joined() + text(piece.conflict.current)
                at = max(at, piece.lines.upperBound)
            }
            return out + lines[at..<max(at, range.upperBound)].map(text).joined()
        }

        /// Where those lines are in the text, the whole of each open piece included.
        func range(_ range: Range<Int>, _ pieces: [Piece]) -> NSRange {
            let whole = lines[range] + pieces.map(\.conflict.whole)
            guard let start = whole.map(\.location).min(), let end = whole.map(NSMaxRange).max() else {
                // Before the piece that starts there, not between its marker lines.
                let next = open.first { $0.lines.lowerBound == range.lowerBound && !$0.lines.isEmpty }
                let line = range.lowerBound < lines.count ? lines[range.lowerBound].location : string.length
                return NSRange(location: next?.conflict.whole.location ?? line, length: 0)
            }
            return NSRange(location: start, length: end - start)
        }
    }

    // MARK: lines

    /// Lines of the old text and the lines that replaced them.
    struct Hunk: Equatable {
        let base: Range<Int>, new: Range<Int>
    }

    private static func ranges(_ string: NSString, _ range: NSRange) -> [NSRange] {
        var out: [NSRange] = [], at = range.location
        while at < NSMaxRange(range) {
            let line = string.lineRange(for: NSRange(location: at, length: 0))
            out.append(line)
            at = NSMaxRange(line)
        }
        return out
    }

    private static func lines(_ string: NSString) -> [String] {
        ranges(string, NSRange(location: 0, length: string.length)).map(string.substring)
    }

    /// Limit: with over 4000 different lines the changed part counts as one hunk, because the diff's memory grows with
    /// the square of their number.
    static func hunks(from old: [Int], to new: [Int]) -> [Hunk] {
        let same = zip(old, new).prefix { $0 == $1 }.count
        let tail = zip(old.dropFirst(same).reversed(), new.dropFirst(same).reversed()).prefix { $0 == $1 }.count
        let before = old[same..<old.count - tail], after = new[same..<new.count - tail]
        guard !before.isEmpty || !after.isEmpty else { return [] }
        var counts: [Int: Int] = [:]
        for line in before { counts[line, default: 0] += 1 }
        for line in after { counts[line, default: 0] -= 1 }
        guard counts.values.reduce(0, { $0 + abs($1) }) <= 4000 else {
            return [Hunk(base: before.indices, new: after.indices)]
        }
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in after.difference(from: before) {
            switch change {
            case .remove(let offset, _, _): removed.insert(same + offset)
            case .insert(let offset, _, _): inserted.insert(same + offset)
            }
        }
        var out: [Hunk] = [], i = same, j = same
        while i < before.endIndex || j < after.endIndex {
            let start = (i, j)
            while removed.contains(i) || inserted.contains(j) {
                if removed.contains(i) { i += 1 } else { j += 1 }
            }
            if start == (i, j) {
                i += 1
                j += 1
            } else {
                out.append(Hunk(base: start.0..<i, new: start.1..<j))
            }
        }
        return out
    }

    /// Where lines of the buffer are in the base: an edited line is where the lines it replaced were.
    private static func inBase(_ lines: Range<Int>, through hunks: [Hunk]) -> Range<Int> {
        func moved(_ line: Int, past hunk: Hunk?) -> Int {
            hunk.map { $0.base.upperBound + line - $0.new.upperBound } ?? line
        }
        let first = hunks.last { $0.new.upperBound <= lines.lowerBound || $0.new.lowerBound < lines.lowerBound }
        let last = hunks.last { $0.new.lowerBound < lines.upperBound }
        let start =
            first.map { $0.new.upperBound > lines.lowerBound ? $0.base.lowerBound : moved(lines.lowerBound, past: $0) }
            ?? lines.lowerBound
        let end =
            last.map { $0.new.upperBound > lines.upperBound ? $0.base.upperBound : moved(lines.upperBound, past: $0) }
            ?? lines.upperBound
        return start..<max(start, end)
    }

    /// The changed places of the base, those that meet joined. Neighbouring lines don't meet, but a line put in right
    /// beside a changed one does, because which of the two goes first isn't known.
    private static func clusters(_ ranges: [Range<Int>]) -> [Range<Int>] {
        let insertions = Set(ranges.filter(\.isEmpty).map(\.lowerBound))
        return ranges.sorted { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }.reduce(into: []) {
            out, next in
            if let last = out.last,
                next.lowerBound < last.upperBound
                    || (next.lowerBound == last.upperBound && insertions.contains(next.lowerBound))
            {
                out[out.count - 1] = last.lowerBound..<max(last.upperBound, next.upperBound)
            } else {
                out.append(next)
            }
        }
    }

    private static func within(_ change: Range<Int>, _ cluster: Range<Int>) -> Bool {
        change.lowerBound >= cluster.lowerBound && change.upperBound <= cluster.upperBound
    }
}
