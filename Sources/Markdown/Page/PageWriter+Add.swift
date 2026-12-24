import Foundation

/// Putting a new block on a page: what "/" offers on an empty line, and a picture pasted or dropped.
extension PageWriter {
    /// What "/" puts in: an empty paragraph of a shape, or a block written whole.
    public enum Addition: Equatable, Hashable, Sendable {
        case shape(Shape), table, rule
    }

    /// `what` in place of the words at `typed` ("/head"), which are all their line has.
    public func add(_ what: Addition, over typed: NSRange) -> Edit {
        switch what {
        case .shape(let shape):
            let turned = turn(typed, into: shape)
            let whole = turned.map { text.replacingCharacters(in: $0.range, with: $0.text) as NSString } ?? text
            let words = turned?.selection ?? typed, made = whole.replacingCharacters(in: words, with: "")
            let change = Self.change(from: text, to: made as NSString)
            return Edit(change.range, change.made, caret: words.location)
        case .table: return put(Self.table, over: typed, caret: 2)
        case .rule: return put("---", over: typed)
        }
    }

    /// Three columns with a header and two rows, all empty.
    private static let table: String = {
        let row = { (cell: String) in "|" + String(repeating: " \(cell) |", count: 3) }
        return [row("   "), row("---"), row("   "), row("   ")].joined(separator: "\n")
    }()

    /// A table on the empty line at `caret`, or after the block there, with the caret in its first cell.
    public func addTable(at caret: Int) -> Edit {
        let index = map.row(at: caret), row = map.rows[index]
        if row.kind == .text, row.text.length == 0 { return put(Self.table, over: row.text, caret: 2) }
        return insert(Self.table, after: block(index).upperBound, caret: 2)
    }

    /// A picture in a paragraph of its own: on the empty line at `caret`, or after the block there.
    public func addPicture(_ address: String, name: String, at caret: Int) -> Edit {
        let index = map.row(at: caret), row = map.rows[index]
        let picture = "![\(name)](\(address))"
        if row.kind == .text, row.text.length == 0 { return put(picture, over: row.text) }
        return insert(picture, after: block(index).upperBound)
    }

    /// A block with a paragraph of its own before the row `at` (or after the last one).
    public func insertPicture(_ address: String, name: String, before at: Int) -> Edit {
        let picture = "![\(name)](\(address))"
        guard at > 0 else {
            return Edit(NSRange(location: 0, length: 0), picture + "\n\n", caret: picture.utf16.count + 2)
        }
        return insert(picture, after: at - 1)
    }

    /// The caret goes to `caret` in what's made, or to the paragraph after it.
    private func insert(_ made: String, after index: Int, caret: Int? = nil) -> Edit {
        let end = NSMaxRange(lines(index...index)), isLast = index == map.rows.count - 1
        let made = "\n\n" + made + (isLast ? "\n\n" : isFollowed(end) ? "\n" : "")
        let next = isLast ? end + made.utf16.count : map.rows[index + 1].text.location + made.utf16.count
        return Edit(NSRange(location: end, length: 0), made, caret: caret.map { end + 2 + $0 } ?? next)
    }

    /// `made` on lines of its own in place of a paragraph's words; the caret goes to `caret` in it, or to the paragraph
    /// after it.
    private func put(_ made: String, over words: NSRange, caret: Int? = nil) -> Edit {
        let index = map.row(at: words.location), row = map.rows[index]
        // Out of its list or quote first.
        if row.marker != nil || row.quote > 0 || row.kind.isHeading {
            let plain = plain(index), length = words.length
            let whole = text.replacingCharacters(in: plain.range, with: plain.text)
            let edit = PageWriter(whole, PageMap(whole)).put(
                made, over: NSRange(location: plain.selection.location, length: length), caret: caret)
            let change = Self.change(
                from: text, to: (whole as NSString).replacingCharacters(in: edit.range, with: edit.text) as NSString)
            return Edit(change.range, change.made, caret: edit.selection.location)
        }
        let end = NSMaxRange(words), isLast = index == map.rows.count - 1
        let above = isPreceded(lineStart(words.location)) ? "\n" : ""
        let below = isLast ? "\n\n" : isFollowed(end) ? "\n" : ""
        let whole = above + made + below
        let next = isLast ? whole.utf16.count : whole.utf16.count + map.rows[index + 1].text.location - end
        return Edit(words, whole, caret: words.location + (caret.map { above.utf16.count + $0 } ?? next))
    }
}
