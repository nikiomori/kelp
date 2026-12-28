import AppKit

// The editor's text, and reads of a text that need no view: whether it can be edited, its line breaks, its indent, and
// what two versions don't share.

extension CodeEditor {
    /// The text, as a String of Swift's own. A String over a text view's text gives its characters one by one, and
    /// whoever read it all took ten times longer. `string` is the text without a copy, for what a key asks.
    public var text: String {
        var units = [unichar](repeating: 0, count: string.length)
        string.getCharacters(&units)
        return String(decoding: units, as: UTF16.self)
    }
    public var string: NSString { textView.string as NSString }

    /// Whether editing `text` keeps the window responsive.
    public static func canEdit(_ text: String) -> Bool {
        var contents = text
        guard contents.utf8.count <= readOnlyLimit else { return false }
        return contents.withUTF8 { buffer in
            guard var next = buffer.baseAddress else { return true }
            let end = next + buffer.count
            while end - next > longestEditableLine {
                guard let hit = memchr(next, 10, longestEditableLine) else { return false }
                next = UnsafePointer(hit.assumingMemoryBound(to: UInt8.self)) + 1
            }
            return true
        }
    }

    /// Counts the line breaks in `contents` with memchr over its UTF-8, because a Swift loop over 5 MB took 150 ms in a
    /// debug build.
    static func breaks(in contents: String) -> Int {
        var contents = contents
        return contents.withUTF8 { buffer in
            guard var next = buffer.baseAddress else { return 0 }
            let end = next + buffer.count
            var count = 0
            while let hit = memchr(next, 10, end - next) {
                count += 1
                next = UnsafePointer(hit.assumingMemoryBound(to: UInt8.self)) + 1
            }
            return count
        }
    }

    /// The middle part two texts don't share: what's in `before`, and what's in `after`. It never splits a surrogate
    /// pair. The texts are compared a piece at a time with memcmp, because two copies of a 5 MB text, one per tab
    /// following the disk, took their time.
    static func changed(_ before: NSString, _ after: NSString) -> (old: NSRange, new: NSRange) {
        let oldCount = before.length, newCount = after.length, shorter = min(oldCount, newCount)
        let piece = 4096
        var a = [unichar](repeating: 0, count: piece), b = [unichar](repeating: 0, count: piece)
        /// How many of the `n` characters at `x` in `before` and `y` in `after` match, from the start (or the end).
        func matching(_ x: Int, _ y: Int, _ n: Int, fromEnd: Bool) -> Int {
            before.getCharacters(&a, range: NSRange(location: x, length: n))
            after.getCharacters(&b, range: NSRange(location: y, length: n))
            if memcmp(a, b, n * MemoryLayout<unichar>.size) == 0 { return n }
            var same = 0
            while fromEnd ? a[n - 1 - same] == b[n - 1 - same] : a[same] == b[same] { same += 1 }
            return same
        }
        var head = 0, tail = 0
        while head < shorter {
            let n = min(piece, shorter - head), same = matching(head, head, n, fromEnd: false)
            head += same
            if same < n { break }
        }
        while tail < shorter - head {
            let n = min(piece, shorter - head - tail)
            let same = matching(oldCount - tail - n, newCount - tail - n, n, fromEnd: true)
            tail += same
            if same < n { break }
        }
        if head > 0, UTF16.isLeadSurrogate(before.character(at: head - 1)) { head -= 1 }
        if tail > 0, UTF16.isTrailSurrogate(before.character(at: oldCount - tail)) { tail -= 1 }
        return (
            NSRange(location: head, length: oldCount - head - tail),
            NSRange(location: head, length: newCount - head - tail)
        )
    }

    /// Scrolls `line` (1-based) to the top of what's on screen; the cursor stays.
    public func scroll(toLine line: Int) {
        let string = textView.string as NSString
        guard let lm = textView.layoutManager, string.length > 0,
            let start = lineIndex.start(ofLine: max(0, line - 1), in: string), start < string.length
        else { return }
        let top = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: start), effectiveRange: nil).minY
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    public var selectedText: String? {
        let string = textView.string as NSString
        let parts = textView.cursors.filter { $0.length > 0 }.map { string.substring(with: $0) }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// The 1-based lines of the first selection. A line selected with its line break (a triple-click) is that line
    /// alone.
    public var selectedLines: ClosedRange<Int>? {
        let selection = textView.selectedRange(), string = textView.string as NSString
        let end =
            selection.length > 0 && string.character(at: NSMaxRange(selection) - 1) == 10
            ? NSMaxRange(selection) - 1 : NSMaxRange(selection)
        return lineIndex.line(at: selection.location, in: string) + 1...lineIndex.line(at: end, in: string) + 1
    }

    /// 1-based line/column of the primary cursor.
    public var cursor: (line: Int, column: Int)? {
        lineIndex.position(of: textView.selectedRange().location, in: textView.string as NSString)
    }

    /// Whether the text can be changed here. It may change while the text is shown: a file that was only read becomes
    /// one to edit once it is converted.
    public var isEditable: Bool {
        get { textView.isEditable }
        set { textView.isEditable = newValue }
    }

    /// Takes back the text's changes, for a view that shows the text another way (a CSV's table).
    public var undoManager: UndoManager? { undoManager(for: textView) }

    /// Primary selection in UTF-16 units.
    public var selectedRange: NSRange { textView.selectedRange() }

    /// Where the one selection's first line is on screen, in `view`'s coordinates. Nil with no selection, with several,
    /// or with one scrolled out of sight.
    public var selectionRect: NSRect? {
        let selection = textView.selectedRange(), string = textView.string as NSString
        guard textView.cursors.count == 1, selection.length > 0, let lm = textView.layoutManager,
            let tc = textView.textContainer
        else { return nil }
        let line = NSIntersectionRange(
            selection, string.lineRange(for: NSRange(location: selection.location, length: 0)))
        let glyphs = lm.glyphRange(forCharacterRange: line.length > 0 ? line : selection, actualCharacterRange: nil)
        let box = lm.boundingRect(forGlyphRange: glyphs, in: tc).offsetBy(
            dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
        let shown = textView.visibleRect.intersection(box)
        return shown.isEmpty ? nil : view.convert(shown, from: textView)
    }
}
