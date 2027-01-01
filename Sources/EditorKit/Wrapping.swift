import AppKit

extension CodeEditor {
    /// Where a wrapped line's next rows start (VS Code's `editor.wrappingIndent`).
    public enum WrappingIndent: String, Sendable {
        case none, same, indent
    }
}

/// A wrapped line's next rows start at the line's own indentation. The container says so row by row as lines are laid
/// out, rather than as a paragraph style per line, because those would cost every line of a 5 MB file on opening, and
/// on every edit that re-indents one.
final class WrappingContainer: NSTextContainer {
    /// The wrapping indent the editor chose. While it's `none` or nothing wraps, the container is a plain rectangle,
    /// and the layout manager keeps its faster ways.
    var hanging = CodeEditor.WrappingIndent.none
    /// One space of the editor's font.
    var space: CGFloat = 8

    /// The page with an open table, whose cells are each a column of their own.
    private var page: PageLayout? { (layoutManager as? EditorLayoutManager)?.page.flatMap { $0.isOn ? $0 : nil } }

    /// Whether the lines are Markdown's as it's written, each as wide as it may be (`EditorTextView.styleWritten`).
    private var isWritten: Bool { (layoutManager as? EditorLayoutManager)?.page?.isWritten == true }

    override var isSimpleRectangularTextContainer: Bool { hanging == .none && page?.grid == nil && !isWritten }

    override func lineFragmentRect(
        forProposedRect proposed: NSRect, at index: Int, writingDirection: NSWritingDirection,
        remaining: UnsafeMutablePointer<NSRect>?
    ) -> NSRect {
        var rect = super.lineFragmentRect(
            forProposedRect: proposed, at: index, writingDirection: writingDirection, remaining: remaining)
        if let page, let grid = page.grid {
            remaining?.pointee = .zero
            let (x, width) = grid.span(at: index) ?? (rect.minX, max(1, page.column - rect.minX))
            return NSRect(x: x, y: rect.minY, width: width, height: rect.height)
        }
        if isWritten, let storage = layoutManager?.textStorage, index < storage.length {
            // A line its author broke stays whole while there's room; a longer one wraps at the page's column.
            guard let width = storage.attribute(PageKey.writtenWidth, at: index, effectiveRange: nil) as? CGFloat,
                width > size.width
            else { return rect }
            rect.size.width = min(rect.width, PageLook.column - rect.minX)
            return rect
        }
        guard hanging != .none, index > 0, let string = layoutManager?.textStorage?.string as NSString?,
            index <= string.length,
            string.character(at: index - 1) != 10
        else { return rect }
        let line = lineStart(in: string, at: index - 1)
        let moved = min(indent(of: string, line: line), rect.width / 2)   // so a deeply indented line keeps some room
        rect.origin.x += moved
        rect.size.width -= moved
        return rect
    }

    /// A line's start, and how far from it no line break was seen. A line's rows are laid out one after another, and
    /// looking back to the start for each row of a 95k-character line was 79 ms a key. The editor forgets this on
    /// every edit (`edited`).
    private var known: (start: Int, through: Int)?
    func edited() { known = nil }

    private func lineStart(in string: NSString, at index: Int) -> Int {
        if let cached = known, cached.start <= index {
            if index <= cached.through { return cached.start }
            var scan = cached.through + 1
            while scan <= index, string.character(at: scan) != 10 { scan += 1 }
            if scan > index {
                known = (cached.start, index)
                return cached.start
            }
        }
        let start = string.lineRange(for: NSRange(location: index, length: 0)).location
        known = (start, index)
        return start
    }

    private func indent(of string: NSString, line start: Int) -> CGFloat {
        let columns = Folds.indent(NSRange(location: start, length: min(200, string.length - start)), in: string) ?? 0
        return CGFloat(columns + (hanging == .indent ? 4 : 0)) * space
    }
}
