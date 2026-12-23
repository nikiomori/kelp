import Core
import Foundation

/// Flat rows for a diff table. One place builds them, so the inline and side-by-side layouts stay consistent.
enum DiffRow: Equatable, Sendable {
    case file(path: String, additions: Int, deletions: Int)
    case hunk(file: Int, index: Int, header: String)
    /// Unchanged lines between hunks, collapsed: the new file's `from..<from+lines`. `context` is the function git
    /// names in the next hunk's header.
    case gap(file: Int, from: Int, lines: Int, context: String)
    case line(file: Int, DiffLine)   // inline
    case pair(file: Int, left: DiffLine?, right: DiffLine?)   // side-by-side
    case picture(file: Int)   // an image's old and new version (`DiffPictureView`)
    case lock(file: Int, LockRow)   // the packages a lock file changed, in place of its lines
    case binary(path: String)
    case tooLarge(path: String)   // a file past what one diff reply carries (`FileDiff.tooLarge`)
}

enum DiffRows {
    /// Pairs deletions with the additions that follow them; context lines appear on both sides.
    static func pairs(_ lines: [DiffLine]) -> [(DiffLine?, DiffLine?)] {
        var out: [(DiffLine?, DiffLine?)] = []
        var index = 0
        while index < lines.count {
            if lines[index].kind == .context {
                out.append((lines[index], lines[index]))
                index += 1
                continue
            }
            var dels: [DiffLine] = [], adds: [DiffLine] = []
            while index < lines.count, lines[index].kind == .del {
                dels.append(lines[index])
                index += 1
            }
            while index < lines.count, lines[index].kind == .add {
                adds.append(lines[index])
                index += 1
            }
            for index in 0..<max(dels.count, adds.count) {
                out.append((index < dels.count ? dels[index] : nil, index < adds.count ? adds[index] : nil))
            }
        }
        return out
    }

    /// The key of a gap the user opened: its file and where it starts, for the lines `build` shows in its place.
    static func gapKey(_ path: String, _ from: Int) -> String { "\(path):\(from)" }

    /// The text after a hunk header's "@@ … @@": the function or type git found above it ("" when none).
    static func context(_ header: String) -> String {
        guard let range = header.range(of: "@@", options: .backwards), range.lowerBound > header.startIndex else {
            return ""
        }
        return header[range.upperBound...].trimmingCharacters(in: .whitespaces)
    }

    /// `opened` holds the unchanged lines of the gaps the user opened, by `gapKey`, shown in the gaps' place.
    /// `locks` holds the packages of the lock files that were read.
    static func build(
        _ files: [FileDiff], sideBySide: Bool, opened: [String: [DiffLine]] = [:], locks: LockDiffs = LockDiffs()
    ) -> [DiffRow] {
        var rows: [DiffRow] = []
        for (fi, f) in files.enumerated() {
            rows.append(.file(path: f.path, additions: f.additions, deletions: f.deletions))
            // An image that is text too (an SVG) shows its pictures over its changed lines.
            let pictured = PictureSides(f, live: false) != nil
            if pictured { rows.append(.picture(file: fi)) }
            if let changes = locks.changes(f.path) {
                guard locks.lines.contains(f.path) else {
                    rows += LockRow.build(changes, whole: locks.whole.contains(f.path)).map { .lock(file: fi, $0) }
                    continue
                }
                rows.append(.lock(file: fi, .bar(lines: true)))
            }
            if f.tooLarge == true {
                rows.append(.tooLarge(path: f.path))
                continue
            }
            if f.binary {
                if !pictured { rows.append(.binary(path: f.path)) }
                continue
            }
            var prevEnd: Int?
            for (hi, h) in f.hunks.enumerated() {
                if let gapStart = prevEnd, h.newStart > gapStart {
                    if let shown = opened[gapKey(f.path, gapStart)] {
                        rows += shown.map { sideBySide ? .pair(file: fi, left: $0, right: $0) : .line(file: fi, $0) }
                    } else {
                        rows.append(
                            .gap(file: fi, from: gapStart, lines: h.newStart - gapStart, context: context(h.header)))
                    }
                }
                rows.append(.hunk(file: fi, index: hi, header: h.header))
                if sideBySide {
                    for (l, r) in pairs(h.lines) { rows.append(.pair(file: fi, left: l, right: r)) }
                } else {
                    for l in h.lines { rows.append(.line(file: fi, l)) }
                }
                prevEnd = h.newStart + h.lines.count { $0.newLine != nil }
            }
        }
        return rows
    }
}

/// A row of the review table: a diff row, or a comment shown under the line it is about.
enum ReviewRow: Equatable, Sendable {
    case diff(DiffRow)
    case comment(DiffComment)
    /// A comment being written, in a card under its line. The view places it; it isn't built here.
    case draft
}

extension DiffRows {
    /// The part of two versions of a line that differs: what's left after the common start and end (UTF-16 ranges).
    /// Limit: one range per line, not a word-by-word diff; enough to spot the edit, as VS Code's first pass does.
    static func changedRanges(_ before: String, _ after: String) -> (NSRange, NSRange) {
        let old = Array(before.utf16), new = Array(after.utf16)
        var prefix = 0
        while prefix < min(old.count, new.count), old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(old.count, new.count) - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        return (
            NSRange(location: prefix, length: old.count - prefix - suffix),
            NSRange(location: prefix, length: new.count - prefix - suffix)
        )
    }

    /// The changed range of every line that has a counterpart on the other side, keyed by "file:d:oldLine" or
    /// "file:a:newLine".
    static func changedWords(_ diffs: [FileDiff]) -> [String: NSRange] {
        var out: [String: NSRange] = [:]
        for (fi, f) in diffs.enumerated() {
            for hunk in f.hunks {
                for (left, right) in pairs(hunk.lines) {
                    guard let left, let right, left.kind == .del, right.kind == .add, let oldLine = left.oldLine,
                        let newLine = right.newLine
                    else {
                        continue
                    }
                    let (a, b) = changedRanges(left.text, right.text)
                    out["\(fi):d:\(oldLine)"] = a
                    out["\(fi):a:\(newLine)"] = b
                }
            }
        }
        return out
    }

    /// The table's rows. A comment that isn't resolved goes under its last line, once. A comment on a removed line
    /// (`side` "old") goes under that removed line, and any other under the new file's line. A comment from before
    /// comments had sides keeps only a line number, so a line of the new file takes it, and a deleted line takes it
    /// only when the new file has no such line.
    /// `hideFileRows` is one-file mode, where the bar already names the file. Elsewhere a file with one hunk has no row
    /// for it: the file's own band stages it.
    static func reviewRows(
        _ diffs: [FileDiff], comments: [DiffComment], sideBySide: Bool, hideFileRows: Bool,
        opened: [String: [DiffLine]] = [:], locks: LockDiffs = LockDiffs()
    ) -> [ReviewRow] {
        var newLines = Set<String>()
        for (fi, f) in diffs.enumerated() {
            for h in f.hunks { for l in h.lines { if let newLine = l.newLine { newLines.insert("\(fi):\(newLine)") } } }
        }
        func under(_ fi: Int, _ diffLine: DiffLine) -> [ReviewRow] {
            let here = comments.filter { $0.file == diffs[fi].path && $0.state != .resolved }
            if let newLine = diffLine.newLine {
                return here.filter { $0.side != "old" && $0.endLine == newLine }.map { .comment($0) }
            }
            guard let oldLine = diffLine.oldLine else { return [] }
            let unsided = !newLines.contains("\(fi):\(oldLine)")
            return here.filter { $0.endLine == oldLine && ($0.side == "old" || ($0.side == nil && unsided)) }.map {
                .comment($0)
            }
        }
        let all = build(diffs, sideBySide: sideBySide, opened: opened, locks: locks)
        /// The packages each lock file shows, whose comments go under them.
        var packages: [Int: Set<String>] = [:]
        for case .lock(let file, .package(let change)) in all { packages[file, default: []].insert(change.summary) }
        func open(_ file: Int) -> [DiffComment] {
            comments.filter { $0.file == diffs[file].path && $0.state != .resolved }
        }
        /// The comments on the file as a whole.
        func whole(_ file: Int) -> [ReviewRow] { open(file).filter { $0.endLine == 0 }.map { .comment($0) } }
        var out: [ReviewRow] = []
        for row in all {
            if hideFileRows, case .file = row { continue }
            if !hideFileRows, case .hunk(let file, _, _) = row, diffs[file].hunks.count == 1 {
                // its band stands for it
            } else {
                out.append(.diff(row))
            }
            switch row {
            case .picture(let file): out += whole(file)
            case .lock(let file, .bar(lines: true)): out += whole(file)
            case .lock(let file, .bar(lines: false)):   // what has no row of its own here, a line's too, isn't lost
                out += open(file).filter { $0.endLine != 0 || packages[file]?.contains($0.quote) != true }
                    .map { .comment($0) }
            case .lock(let file, .package(let change)):
                out += open(file).filter { $0.endLine == 0 && $0.quote == change.summary }.map { .comment($0) }
            // A lock file that can't be read any more shows its lines alone.
            case .hunk(let file, 0, _)
            where LockFile(path: diffs[file].path) != nil
                && locks.changes(diffs[file].path) == nil:
                out += whole(file)
            case .line(let file, let line): out += under(file, line)
            case .pair(let file, let left, let right):
                if let line = right ?? left { out += under(file, line) }
                // the removed line beside an added one takes its own comments
                if let left, right != nil, left.kind == .del { out += under(file, left) }
            default: break
            }
        }
        return out
    }
}

extension DiffRows {
    /// `rows` without what is under the bands of the files `folded` names.
    static func folding(_ rows: [ReviewRow], _ folded: (String) -> Bool) -> [ReviewRow] {
        var hidden = false
        return rows.filter { row in
            guard case .diff(.file(let path, _, _)) = row else { return !hidden }
            hidden = folded(path)
            return true
        }
    }
}
