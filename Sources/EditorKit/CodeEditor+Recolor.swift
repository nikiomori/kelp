import AppKit

/// After an edit the tree caught up with at once (a text short enough to parse on the main thread), only what the
/// parse changed and the edited lines are colored again, inside what was colored: the query over three screens took
/// a quarter of a key's time. What the edit can't be followed through colors it all again, as before.
extension CodeEditor {
    /// Called from `didProcessEditing`, where the layout manager hasn't moved its colors yet: what to color is noted
    /// here and colored at the next pass (`recolorChanged`). `edited` is in the new text, `delta` longer than it was.
    func willRecolor(_ edited: NSRange, _ delta: Int, described: Bool) {
        guard let highlighter, described, highlighter.dirty == nil, let changed = highlighter.changed,
            let was = colored, let now = Self.colored(was, after: edited, delta: delta)
        else {
            colored = nil
            highlighter?.dirty = nil
            return
        }
        colored = now
        highlighter.dirty = changed + [edited]
    }

    /// The colored range after an edit that put `edited` where `edited.length - delta` characters were: moved or grown
    /// with it, or nil when the edit runs over its edge.
    static func colored(_ was: NSRange, after edited: NSRange, delta: Int) -> NSRange? {
        let oldEnd = NSMaxRange(edited) - delta
        if oldEnd <= was.location { return NSRange(location: was.location + delta, length: was.length) }
        if edited.location >= NSMaxRange(was) { return was }
        guard edited.location >= was.location, oldEnd <= NSMaxRange(was) else { return nil }
        return NSRange(location: was.location, length: was.length + delta)
    }

    /// Colors the noted ranges again, each to whole lines and inside what is colored. A language inside the text (a
    /// fenced block, `<script>`) that one touches is colored again whole, as its own parse may change any of its lines.
    func recolorChanged(_ highlighter: SyntaxHighlighter) {
        guard let dirty = highlighter.dirty else { return }
        highlighter.dirty = nil
        guard let colored else { return }
        let string = textView.string as NSString
        let all = NSRange(location: 0, length: string.length)
        var done: [NSRange] = []
        func color(_ range: NSRange) {
            let part = NSIntersectionRange(string.lineRange(for: NSIntersectionRange(range, all)), colored)
            guard part.length > 0, !done.contains(where: { NSIntersectionRange($0, part) == part }) else { return }
            done.append(part)
            for inside in highlighter.color(part, in: textView) { color(inside) }
        }
        for range in dirty { color(range) }
    }
}
