import Foundation

/// A merge conflict as git writes it into a file: `<<<<<<<`, the current side, `|||||||` and the base (with diff3, if
/// any), `=======`, the incoming side, `>>>>>>>`. Ranges are in UTF-16, as the editor's are.
struct MergeConflict: Equatable {
    /// The whole block, from the start of the `<<<<<<<` line to the end of the `>>>>>>>` line, with its line break.
    let whole: NSRange
    let current: NSRange, incoming: NSRange
    /// True for a piece Kelp made of unsaved edits and the version on disk (`SameFile`), and then the agent that saved
    /// that version, if known.
    var unsaved = false, agent: String?

    // The marker lines of such a piece, in English like git's.
    private static let mineMark = "<<<<<<< Yours, not saved", diskMark = ">>>>>>> On disk", byMark = ", saved by "

    /// Both versions of lines that the user and someone else changed, as one block.
    static func piece(mine: String, disk: String, agent: String?) -> String {
        let end = (mine + disk).utf8.contains(13) ? "\r\n" : "\n"
        let whole = [mine, disk].allSatisfy { $0.isEmpty || $0.last?.isNewline == true }
        func closed(_ text: String) -> String { text.isEmpty || text.last?.isNewline == true ? text : text + end }
        return mineMark + end + closed(mine) + "=======" + end + closed(disk) + diskMark
            + (agent.map { byMark + $0 } ?? "") + (whole ? end : "")
    }

    /// How many pieces of unsaved edits are left to settle. Marker lines left by a half deleted one count as one.
    static func unsettled(in text: String) -> Int {
        let marks = "(?m)^(\(mineMark)|\(diskMark))"
        guard (text as NSString).range(of: marks, options: .regularExpression).location != NSNotFound else { return 0 }
        return max(1, all(in: text).count(where: \.unsaved))
    }

    enum Keep { case current, incoming, both }

    /// Every conflict in `text`, in order. A marker counts only at the start of a line, followed by a space or the end
    /// of the line, and only where it belongs: a lone `=======` (a Markdown heading's underline) or an unfinished block
    /// isn't a conflict.
    static func all(in text: String) -> [MergeConflict] {
        let string = text as NSString
        guard string.range(of: "<<<<<<<").location != NSNotFound else { return [] }
        var found: [MergeConflict] = []
        var start: Int?, currentStart = 0, currentEnd: Int?, incomingStart: Int?
        var at = 0
        while at < string.length {
            let line = string.lineRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(line)
            guard let marker = marker(string, line) else { continue }
            switch marker {
            case "<": (start, currentStart, currentEnd, incomingStart) = (line.location, at, nil, nil)
            case "|" where start != nil && currentEnd == nil: currentEnd = line.location
            case "=" where start != nil && incomingStart == nil:
                currentEnd = currentEnd ?? line.location
                incomingStart = at
            case ">":
                if let start, let currentEnd, let incomingStart {
                    let head = string.substring(with: string.lineRange(for: NSRange(location: start, length: 0)))
                    let tail = string.substring(with: line).trimmingCharacters(in: .newlines)
                    found.append(
                        MergeConflict(
                            whole: NSRange(location: start, length: at - start),
                            current: NSRange(location: currentStart, length: currentEnd - currentStart),
                            incoming: NSRange(location: incomingStart, length: line.location - incomingStart),
                            unsaved: head.hasPrefix(mineMark),
                            agent: tail.hasPrefix(diskMark + byMark)
                                ? String(tail.dropFirst((diskMark + byMark).count)) : nil))
                }
                start = nil
            default: break
            }
        }
        return found
    }

    /// What replaces the whole block when `keep` is picked. A block that ends the file with no line break leaves none.
    func resolved(in text: String, keeping keep: Keep) -> String {
        let string = text as NSString
        let mine = string.substring(with: current), theirs = string.substring(with: incoming)
        let kept =
            switch keep {
            case .current: mine
            case .incoming: theirs
            case .both: mine + theirs
            }
        let ended = string.substring(with: whole).last?.isNewline == true
        return ended || kept.last?.isNewline != true ? kept : String(kept.dropLast())
    }

    /// The text with this conflict resolved.
    func resolving(_ text: String, keeping keep: Keep) -> String {
        (text as NSString).replacingCharacters(in: whole, with: resolved(in: text, keeping: keep))
    }

    /// Returns "<", "|", "=" or ">" when the line is that marker, and nil otherwise.
    static func marker(_ string: NSString, _ line: NSRange) -> Character? {
        guard line.length >= 7 else { return nil }
        let head = string.substring(with: NSRange(location: line.location, length: 7))
        guard let first = head.first, ["<", "|", "=", ">"].contains(first), head.allSatisfy({ $0 == first }) else {
            return nil
        }
        let rest = string.substring(with: NSRange(location: line.location + 7, length: line.length - 7))
        if first == "=" { return rest.trimmingCharacters(in: .newlines).isEmpty ? first : nil }
        return rest.isEmpty || rest.first == " " || rest.first?.isNewline == true ? first : nil
    }
}
