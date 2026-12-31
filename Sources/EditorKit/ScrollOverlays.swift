import AppKit
import DesignKit

/// The editor's scroll view, with views that stay over the text however it scrolls, because its clip view would draw
/// over any other.
final class EditorScrollView: NSScrollView {
    let marks = ScrollMarks()
    let sticky = StickyLines()
    /// Called when the view comes into a window, so a look given while it was off screen is applied then.
    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }

    override func tile() {
        let before = contentView.bounds, numbers = contentView.contentInsets.left
        super.tile()
        keepLeftEdge(before, numbers)
        for overlay in [sticky, marks] where overlay.superview !== self || subviews.last !== overlay {
            addSubview(overlay, positioned: .above, relativeTo: nil)
        }
        let width = ScrollMarks.width
        marks.frame = NSRect(
            x: bounds.maxX - width, y: contentView.frame.minY, width: width, height: contentView.frame.height)
        placeSticky()
        (documentView as? EditorTextView)?.fitPage()   // as high as the pane at least
    }

    /// AppKit lets go of the left edge while the view has no room, and as the line numbers widen. With a line wider
    /// than the pane it doesn't come back, and the start of every line stays under them. A column asked for before
    /// there was room comes to the middle if it's out of sight from there, as one asked for later does.
    private func keepLeftEdge(_ before: NSRect, _ numbers: CGFloat) {
        let clip = contentView, edge = -clip.contentInsets.left, hadRoom = before.width > numbers
        var to = clip.bounds
        guard to.width > -edge, to.minX > edge, before.minX <= -numbers || !hadRoom else { return }
        to.origin.x = !hadRoom && before.minX > edge + to.width ? before.minX - to.width / 2 : edge
        clip.scroll(to: clip.constrainBoundsRect(to).origin)
        reflectScrolledClipView(clip)
    }

    func placeSticky() {
        let height = sticky.height
        sticky.isHidden = height == 0
        let top = isFlipped ? contentView.frame.minY : contentView.frame.maxY - height
        sticky.frame = NSRect(x: 0, y: top, width: bounds.width - ScrollMarks.width, height: height)
    }
}

/// The marks beside the scroller: where the problems, changes, matches and the cursor are in the whole file. A change
/// is a short line in the left half and a problem a dot in the right half, so the two read apart by their form and not
/// only by colour (an orange line is a changed line, an orange dot a warning).
final class ScrollMarks: NSView {
    /// What a mark says, which gives its form.
    enum Form: Int {
        case line   // a match or the cursor: across the strip
        case change   // a git change: the left half
        case problem   // an error or a warning: a dot in the right half
    }
    static let width: CGFloat = 12
    private static let mark: CGFloat = 2
    /// The file's line count, and what's on its lines, 0-based.
    var lines = 1
    var ticks: [(line: Int, color: NSColor, form: Form)] = [] { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // the scroller is under it

    override func draw(_ dirtyRect: NSRect) {
        guard lines > 0 else { return }
        var seen = Set<[Int]>()
        for tick in ticks {
            let row = CGFloat(Int(CGFloat(tick.line) / CGFloat(lines) * bounds.height))
            guard seen.insert([Int(row), tick.form.rawValue]).inserted else { continue }   // a thousand matches
            tick.color.setFill()
            let half = bounds.width / 2
            switch tick.form {
            case .line: NSRect(x: 0, y: row, width: bounds.width, height: Self.mark).fill()
            case .change: NSRect(x: 0, y: row, width: half, height: Self.mark).fill()
            case .problem:
                // As wide as the half, centred on the line and kept inside the strip.
                let top = min(max(0, row + Self.mark / 2 - half / 2), bounds.height - half)
                NSBezierPath(ovalIn: NSRect(x: half, y: top, width: half, height: half)).fill()
            }
        }
    }
}

/// The lines that open the scopes around the top of what's on screen. A click goes to one.
final class StickyLines: NSView {
    static let most = 5
    var onLine: ((Int) -> Void)?
    private let stack = NSStackView()
    private var shown: [Int] = []
    var height: CGFloat { CGFloat(shown.count) * rowHeight + (shown.isEmpty ? 0 : 1) }
    private var rowHeight: CGFloat = 16

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor), line.leadingAnchor.constraint(equalTo: leadingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    override var isFlipped: Bool { true }

    /// Shows `lines`, unless they are shown already; `restyled` shows them again in a new `look` (a theme switched).
    func show(
        _ lines: [(line: Int, text: String)], look: (font: NSFont, text: NSColor, background: NSColor), indent: CGFloat,
        rowHeight: CGFloat, restyled: Bool = false
    ) {
        guard restyled || lines.map(\.line) != shown || self.rowHeight != rowHeight else { return }
        shown = lines.map(\.line)
        self.rowHeight = rowHeight
        layer?.backgroundColor = look.background.cgColor
        stack.setViews(
            lines.map { scope in
                let row = NSTextField(labelWithString: scope.text)
                row.font = look.font
                row.textColor = look.text
                row.lineBreakMode = .byTruncatingTail
                let holder = StickyRow(row, indent: indent, height: rowHeight)
                holder.onClick = { [weak self] in self?.onLine?(scope.line) }
                return holder
            }, in: .top)
    }

    /// A line that goes to its scope when clicked, so it takes the hover grey as a row does.
    private final class StickyRow: NSView {
        var onClick: (() -> Void)?
        init(_ label: NSTextField, indent: CGFloat, height: CGFloat) {
            super.init(frame: .zero)
            trackPointer(.activeInKeyWindow)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: height),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: indent),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                trailingAnchor.constraint(equalTo: label.trailingAnchor)
            ])
        }
        required init?(coder: NSCoder) { fatalError("not from a nib") }
        override func mouseEntered(with event: NSEvent) { fadeBackground(to: .fillHover) }
        override func mouseExited(with event: NSEvent) { fadeBackground(to: nil) }
        /// Pressed, it darkens and dips at once; let go, it springs back, and over it goes to its scope.
        override func mouseDown(with event: NSEvent) {
            fadeBackground(to: .fillSelected, held: true)
            pressDown()
        }
        override func mouseUp(with event: NSEvent) {
            let inside = bounds.contains(convert(event.locationInWindow, from: nil))
            fadeBackground(to: inside ? .fillHover : nil)
            pressUp()
            guard inside else { return }
            onClick?()
        }
    }
}

extension CodeEditor {
    /// Whether the cursor's line is marked: tinted, and ticked beside the scroller. A sample nobody types in (Settings
    /// › Editor's) has no cursor to show.
    public var marksCursor: Bool {
        get { textView.marksCursor }
        set {
            textView.marksCursor = newValue
            textView.needsDisplay = true
            refreshScrollMarks()
        }
    }

    /// How many lines up a scope is looked for, at most.
    private static let stickyReach = 600

    /// Sets the ticks beside the scroller to all there is to mark as of now.
    func refreshScrollMarks() {
        let string = textView.string as NSString
        var ticks: [(line: Int, color: NSColor, form: ScrollMarks.Form)] = changeMarks.map { mark in
            (mark.line, mark.kind == .added ? .textGreen : mark.kind == .changed ? .textOrange : .textRed, .change)
        }
        ticks += textView.findMarks.prefix(2000).map {
            (lineIndex.line(at: $0.location, in: string), NSColor.findHighlightColor, ScrollMarks.Form.line)
        }
        // Problems go last, over what they share a pixel with.
        ticks += problems.map { ($0.line, $0.isError ? NSColor.textRed : NSColor.textOrange, ScrollMarks.Form.problem) }
        ticks.reverse()
        if textView.marksCursor {
            ticks.append(
                (lineIndex.line(at: textView.selectedRange().location, in: string), .tertiaryLabelColor, .line))
        }
        (scroll as? EditorScrollView)?.marks.lines = lineCount
        (scroll as? EditorScrollView)?.marks.ticks = ticks
    }

    /// The 1-based line at the top of what's on screen.
    public var topLine: Int {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return 1 }
        let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: textView.visibleRect.minY), in: tc)
        return lineIndex.line(at: lm.characterIndexForGlyph(at: glyph), in: textView.string as NSString) + 1
    }

    /// Whether the sticky scopes stay for an edit, which they do when it starts below the top line on screen, the one
    /// they were found for.
    func stickyHolds(after edit: Int?) -> Bool {
        guard let edit, let stickyTop, stickyTop == topLine else { return false }
        let string = textView.string as NSString
        return edit >= lineIndex.start(ofLine: stickyTop, in: string) ?? string.length
    }

    func stickyLines() -> [Int] { scopeLines(around: (stickyTop ?? topLine) - 1) }

    /// The scopes around the cursor, outermost first, as `(0-based line, its text)`.
    public var scopesAtCursor: [(line: Int, text: String)] { scopeRows(scopeLines(around: (cursor?.line ?? 1) - 1)) }

    /// The scopes beside the one opened on `line` (0-based), itself among them. They are the scopes as far in, in the
    /// same scope around it (the file, at the top), or Markdown headings of its level. Limit: 5000 lines of it are
    /// looked through.
    public func siblingScopes(ofLine line: Int) -> [(line: Int, text: String)] {
        let string = textView.string as NSString
        guard let start = lineIndex.start(ofLine: line, in: string) else { return [] }
        let own = string.lineRange(for: NSRange(location: start, length: 0))
        let level = Folds.indent(own, in: string), hashes = string.substring(with: own).prefix { $0 == "#" }.count
        var within = NSRange(location: 0, length: string.length)
        if let parent = scopeLines(around: line).last, let parentStart = lineIndex.start(ofLine: parent, in: string),
            let region = foldRegion(string.lineRange(for: NSRange(location: parentStart, length: 0)), in: string)
        {
            within = region
        }
        var found: [Int] = [], at = within.location, lineNumber = lineIndex.line(at: at, in: string)
        while at < NSMaxRange(within), found.count < 500, lineNumber - line < 5000 {
            let current = string.lineRange(for: NSRange(location: at, length: 0))
            let text = string.substring(with: current)
            let same =
                isMarkdown
                ? text.prefix { $0 == "#" }.count == hashes && text.dropFirst(hashes).hasPrefix(" ")
                : Folds.indent(current, in: string) == level && foldRegion(current, in: string, past: 0) != nil
            if same, current.location >= within.location {
                found.append(lineIndex.line(at: current.location, in: string))
            }
            at = NSMaxRange(current)
            lineNumber += 1
        }
        return scopeRows(found)
    }

    private func scopeRows(_ lines: [Int]) -> [(line: Int, text: String)] {
        let string = textView.string as NSString
        return lines.compactMap { line in
            guard let start = lineIndex.start(ofLine: line, in: string) else { return nil }
            return (
                line,
                string.substring(with: string.lineRange(for: NSRange(location: start, length: 0))).trimmingCharacters(
                    in: .newlines)
            )
        }
    }

    /// The scopes around `top`, outermost first: the lines above it that are less indented, or headings, whose fold
    /// reaches it.
    private func scopeLines(around top: Int) -> [Int] {
        let string = textView.string as NSString
        guard top > 0, let at = lineIndex.start(ofLine: top, in: string) else { return [] }
        var found: [Int] = [],
            least = Folds.indent(string.lineRange(for: NSRange(location: at, length: 0)), in: string) ?? Int.max,
            candidate = top - 1
        while candidate >= 0, top - candidate <= Self.stickyReach, found.count < StickyLines.most,
            least > 0 || isMarkdown
        {
            defer { candidate -= 1 }
            guard let start = lineIndex.start(ofLine: candidate, in: string) else { continue }
            let line = string.lineRange(for: NSRange(location: start, length: 0))
            guard let indent = Folds.indent(line, in: string),
                indent < least || (isMarkdown && string.character(at: start) == 35)
            else { continue }
            guard let region = foldRegion(line, in: string, past: at), NSLocationInRange(at, region) else { continue }
            least = min(least, indent)
            found.append(candidate)
        }
        return found.reversed()
    }

    /// Finds the scopes for the top line again. `restyled` draws them again even when they are the same ones, in the
    /// editor's look as it now is.
    func refreshSticky(restyled: Bool = false) {
        guard let view = scroll as? EditorScrollView, let tv = Optional(textView), let lm = tv.layoutManager else {
            return
        }
        stickyTop = topLine
        let rows = scopeRows(stickyEnabled && face == .code ? stickyLines() : [])
        let indent =
            (scroll.verticalRulerView?.ruleThickness ?? 0) + tv.textContainerOrigin.x
            + (tv.textContainer?.lineFragmentPadding ?? 0)
        let row = lm.defaultLineHeight(for: Self.font) + Self.lineExtra
        view.sticky.show(
            rows, look: (Self.font, Self.page.text, Self.page.background), indent: indent, rowHeight: row,
            restyled: restyled)
        view.placeSticky()
    }
}
