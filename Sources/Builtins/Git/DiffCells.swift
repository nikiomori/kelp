import AppKit
import Core
import DesignKit
import KelpKit

@MainActor
extension DiffViewController {

    private func tint(_ kind: DiffLine.Kind) -> NSColor? {
        kind == .add ? .diffAdded : kind == .del ? .diffRemoved : nil
    }
    /// A line's number, and its sign, take the line's colour.
    private func ink(_ kind: DiffLine.Kind) -> NSColor {
        kind == .add ? .textGreen : kind == .del ? .textRed : .secondaryLabelColor
    }
    func number(_ value: Int?, kind: DiffLine.Kind) -> NSTextField {
        lineCell(value.map(String.init) ?? "", font: font, color: ink(kind), align: .right, fill: tint(kind))
    }
    /// The side of a side-by-side row that has no line, hatched as in VS Code.
    func filler() -> NSTextField { lineCell("", font: font, fill: Self.hatch) }
    /// The number columns of a row that has no numbers. Unfilled: a fill there alone reads as a block beside the row.
    func noNumber() -> NSTextField { lineCell("", font: font, fill: nil) }

    /// The cells a line's row is made of. Each is a cell the table set aside when its row scrolled away, or else a new
    /// one. Every look a cell can have is set again here, so nothing of the line it showed before stays.
    static let lineCellId = NSUserInterfaceItemIdentifier("diff.line")
    static let codeCellId = NSUserInterfaceItemIdentifier("diff.code")
    private func lineCell(
        _ string: String, font: NSFont, color: NSColor = .labelColor, align: NSTextAlignment = .left, fill: NSColor?
    ) -> NSTextField {
        let field =
            table.makeView(withIdentifier: Self.lineCellId, owner: nil) as? DiffCell ?? DiffCell(labelWithString: "")
        field.lineBreakMode = .byClipping
        field.identifier = Self.lineCellId
        field.font = font
        field.textColor = color
        field.alignment = align
        field.stringValue = string
        field.fill = fill
        return field
    }
    /// A line's sign before its code, in either layout: side by side too, an added or a removed line isn't told by its
    /// tint alone. An unchanged line gets the same width blank, so the code lines up.
    private func prefix(_ diffLine: DiffLine) -> String {
        diffLine.kind == .add ? " + " : diffLine.kind == .del ? " − " : Self.blank
    }
    /// The sign's room before an unchanged line's code.
    static let blank = "   "
    /// Lines wrap at words and go on under their own code's indent, not under the "+", indented at most half the
    /// column. Tab stops come every four columns, as `height(of:)` counts them. Limit: past 4000 characters (a
    /// minified file) at any character from the edge, which `height(of:)` can count without measuring every such line
    /// on each resize.
    private static func wrap(_ text: String, prefix: String, font: NSFont, width: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle(), space = metrics(font).char
        style.tabStops = []
        style.defaultTabInterval = 4 * space
        guard text.utf16.count <= 4000 else {
            style.lineBreakMode = .byCharWrapping
            return style
        }
        style.lineBreakMode = .byWordWrapping
        style.headIndent = min(CGFloat(indent(prefix, text)) * space, width / 2)
        return style
    }
    /// The number of columns before a line's code: the marker, then the line's leading spaces and tabs.
    nonisolated static func indent(_ prefix: String, _ text: String) -> Int {
        var column = prefix.count
        for character in text {
            if character == " " {
                column += 1
            } else if character == "\t" {
                column = (column / 4 + 1) * 4
            } else {
                break
            }
        }
        return column
    }
    /// The width a code column wraps its lines at.
    private func wrapWidth(_ column: String) -> CGFloat {
        (table.tableColumn(withIdentifier: .init(column))?.width ?? 0) - 4
    }
    /// The part of a line a row shows. A text field takes seconds over a megabyte, and nobody reads that far along one
    /// line.
    static func shown(_ line: String) -> String { line.utf16.count > 20_000 ? String(line.prefix(20_000)) + "…" : line }
    /// A line's code in `column`: "t" inline, "l" and "r" side by side.
    func codeCell(_ diffLine: DiffLine, file: Int, column: String) -> NSTextField {
        let prefix = prefix(diffLine)
        let text = Self.shown(diffLine.text)
        let colored =
            DiffColors.key(file, diffLine).flatMap { syntax[$0] }.map {
                Highlighter.attributed(
                    prefix + text, spans: $0, from: prefix.utf16.count, font: font, colors: syntaxColors)
            }
            ?? NSAttributedString(
                string: prefix + text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let styled = NSMutableAttributedString(attributedString: colored)
        styled.addAttribute(
            .foregroundColor, value: ink(diffLine.kind), range: NSRange(location: 0, length: prefix.utf16.count))
        let key =
            diffLine.kind == .add
            ? diffLine.newLine.map { "\(file):a:\($0)" }
            : diffLine.kind == .del ? diffLine.oldLine.map { "\(file):d:\($0)" } : nil
        if let key, let wordRange = words[key], wordRange.length > 0,
            wordRange.location + wordRange.length <= (text as NSString).length
        {
            styled.addAttribute(
                .backgroundColor, value: diffLine.kind == .add ? NSColor.diffAddedWord : .diffRemovedWord,
                range: NSRange(location: wordRange.location + (prefix as NSString).length, length: wordRange.length))
        }
        markFound(styled, from: (prefix as NSString).length)
        // The text gets its own paragraph style, the same one `height(of:)` measures with, because the field's mode
        // doesn't reach an attributed string.
        styled.addAttribute(
            .paragraphStyle, value: Self.wrap(text, prefix: prefix, font: font, width: wrapWidth(column)),
            range: NSRange(location: 0, length: styled.length))
        let field =
            table.makeView(withIdentifier: Self.codeCellId, owner: nil) as? DiffCell
            ?? DiffCell(labelWithAttributedString: styled)
        field.identifier = Self.codeCellId
        field.maximumNumberOfLines = 0
        field.attributedStringValue = styled
        field.fill = tint(diffLine.kind)
        return field
    }

    /// Scrolls a file's band to the top, with its changes under it; returns false for a file this diff doesn't show.
    @discardableResult func scroll(toFile path: String) -> Bool {
        guard
            let index = rows.firstIndex(where: {
                if case .diff(.file(let filePath, _, _)) = $0 { filePath == path } else { false }
            })
        else { return false }
        table.scrollRowToVisible(min(index + 40, rows.count - 1))
        table.scrollRowToVisible(index)
        return true
    }

    /// Every diff controller made, for `reveal` to look through.
    static let reviews = NSHashTable<DiffViewController>.weakObjects()
    /// Called for a file clicked in Source Control. The review of that workspace on screen scrolls to the file, in
    /// place of a tab of its own. Returns false when no review shows it.
    static func reveal(_ path: String, worktree: String) -> Bool {
        reviews.allObjects.contains {
            $0.single == nil && $0.worktreeId == worktree && $0.view.window != nil && $0.scroll(toFile: path)
        }
    }

    // MARK: keyboard: ⌥→/⌥← files. The steps between changes and comments are Git's commands (`GitBuiltin`), so their
    // keys are the bindings'.
    func key(_ event: NSEvent) -> Bool {
        if event.keyCode == 49, event.modifierFlags.isDisjoint(with: .deviceIndependentFlagsMask) {
            return flipSelectedComment()
        }
        if event.keyCode == 123 || event.keyCode == 124,
            event.modifierFlags.isDisjoint(with: [.option, .command, .control])
        {
            return nudgePicture(event.keyCode == 124 ? 1 : -1)
        }
        guard event.modifierFlags.contains(.option) else { return false }
        switch event.keyCode {
        case 124: return stepFile(1)
        case 123: return stepFile(-1)
        default: return false
        }
    }
    /// Selects the next or the previous file's band.
    private func stepFile(_ by: Int) -> Bool {
        let bands = rows.indices.filter { if case .diff(.file) = rows[$0] { true } else { false } }
        let at = table.selectedRow
        guard let band = by > 0 ? bands.first(where: { $0 > at }) : bands.last(where: { $0 < at }),
            case .diff(.file(let path, _, _)) = rows[band]
        else { return true }
        table.selectRowIndexes([band], byExtendingSelection: false)
        scroll(toFile: path)
        return true
    }
    /// "⌥↑ ⌥↓ changes, ⌥⇧↑ ⌥⇧↓ comments", with the keys the bindings have, as the menus show them.
    var stepsTip: String {
        let key = { [app] in app.extensions.keyText($0) ?? "" }
        let changes = key("git.previousChange") + " " + key("git.nextChange")
        let comments = key("git.previousComment") + " " + key("git.nextComment")
        return String(localized: "\(changes) changes, \(comments) comments")
    }
    /// Whether a band's lines come right under it, with no row for their hunk: the band is the change then.
    private func startsLines(_ band: Int) -> Bool {
        guard rows.indices.contains(band + 1), case .diff(let next) = rows[band + 1] else { return false }
        switch next {
        case .line, .pair: return true
        default: return false
        }
    }
    @objc func nextChange() { jump(1) }
    @objc func prevChange() { jump(-1) }
    /// Jumps to the next (or previous) change or comment, and says which of how many it is.
    func jump(_ dir: Int, comments: Bool = false) {
        let idx = rows.indices.filter {
            switch rows[$0] {
            case .comment: comments
            case .diff(.hunk), .diff(.lock(_, .bar(lines: false))): !comments
            case .diff(.file): !comments && startsLines($0)
            default: false
            }
        }
        let cur = max(table.selectedRow, dir > 0 ? -1 : rows.count)
        guard let target = dir > 0 ? idx.first(where: { $0 > cur }) : idx.last(where: { $0 < cur }),
            let index = idx.firstIndex(of: target)
        else {
            NSSound.beep()
            return
        }
        position.stringValue =
            comments
            ? String(localized: "Comment \(index + 1) of \(idx.count)")
            : String(localized: "Change \(index + 1) of \(idx.count)")
        table.selectRowIndexes([target], byExtendingSelection: false)
        table.scrollRowToVisible(min(target + 8, rows.count - 1))
        table.scrollRowToVisible(target)
    }

    // MARK: long lines wrap

    /// The height of a row: its code wrapped at its column's width (a monospaced font fits so many characters on a
    /// line), a file's band with the room round it. The line count of each line is cached by its text and
    /// width (`wraps`), so a reload or a scroll back measures none again.
    func height(of row: Int) -> CGFloat {
        let lineHeight = Self.lineHeight
        if rows.indices.contains(row), rows[row] == .draft { return Self.draftHeight }   // the comment card
        if rows.indices.contains(row), case .comment(let comment) = rows[row] { return commentHeight(comment) }
        guard rows.indices.contains(row), case .diff(let diffRow) = rows[row] else { return lineHeight }
        if case .picture(let file) = diffRow { return pictureHeight(file) }
        if case .file = diffRow {
            let room = bandRoom(row)
            return TextSize.of(Metrics.panelHeader) + room.top + room.bottom
        }
        switch diffRow {
        case .lock, .binary: return max(lineHeight, Metrics.row)
        default: break
        }
        func lines(_ line: DiffLine?, _ column: String) -> Int {
            guard let line, let tableColumn = table.tableColumn(withIdentifier: .init(column)) else { return 1 }
            let width = tableColumn.width - 4, marked = prefix(line)
            return wraps.count(.init(text: line.text, prefix: marked, width: width, font: font)) {
                wrappedLines(line.text, prefix: marked, width: width)
            }
        }
        let lineCount =
            switch diffRow {
            case .line(_, let line): lines(line, "t")
            case .pair(_, let left, let right): max(lines(left, "l"), lines(right, "r"))
            default: 1
            }
        return lineHeight + CGFloat(max(lineCount, 1) - 1) * (lineHeight - 4)
    }

    /// How many lines a line of code takes wrapped at `width`.
    private func wrappedLines(_ text: String, prefix marked: String, width: CGFloat) -> Int {
        let metrics = Self.metrics(font), fit = max(1, Int(width / metrics.char))
        let shown = Self.shown(text)
        let count = shown.reduce(marked.count) { $0 + ($1 == "\t" ? 4 : 1) }   // a tab counts about four
        guard count > fit else { return 1 }   // most lines fit, so they need no measuring
        guard shown.utf16.count <= Highlighter.maxColored else { return (count + fit - 1) / fit }
        // Word wrap leaves each line's end empty, so counting characters alone would undercount. The text system is
        // asked instead.
        let attributed = NSAttributedString(
            string: marked + text,
            attributes: [.font: font, .paragraphStyle: Self.wrap(text, prefix: marked, font: font, width: width)])
        let tall = attributed.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin
        ).height
        return max(1, Int((tall / metrics.line).rounded(.up)))
    }

    /// A character's width and a line's height in the code's font, measured once per font.
    private static var measured: (font: NSFont, char: CGFloat, line: CGFloat)?
    private static func metrics(_ font: NSFont) -> (char: CGFloat, line: CGFloat) {
        if let cached = measured, cached.font == font { return (cached.char, cached.line) }
        let char = max(1, ("0" as NSString).size(withAttributes: [.font: font]).width)
        let line = NSLayoutManager().defaultLineHeight(for: font)
        measured = (font, char, line)
        return (char, line)
    }

    /// Called when the pane got wider or narrower, so lines wrap at the new width. While the pane is dragged, that
    /// happens once the drag ends (`DiffTable.onResized`), not on every frame of it.
    @objc func columnsResized(_ notification: Notification) {
        guard !table.inLiveResize else {
            table.resizedLive = true
            return
        }
        remeasure()
    }
    func remeasure() { table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count)) }

    /// A hunk's header row, in a file with several: where the hunk is, and its buttons under the pointer.
    func hunkRow(file: Int, hunk: Int, header: String) -> NSView {
        let where_ = NSTextField.label(header, font: .uiMono(TextSize.caption), color: .secondaryLabelColor)
        where_.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [where_, NSView(), HoverStack(views: hunkButtons(file: file, hunk: hunk))])
        stack.spacing = Metrics.gap
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.codeIndent, bottom: 0, right: Metrics.inset)
        return stack
    }
}

/// A cell of a line, on the line's colour. It draws the colour itself: a text field's own background is painted twice
/// under a see-through colour, which came out twice as strong.
final class DiffCell: NSTextField {
    var fill: NSColor? { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        fill?.setFill()
        if fill != nil { bounds.fill(using: .sourceOver) }
        super.draw(dirtyRect)
    }
}

/// How many lines each line of code wraps to, by its text and the width it wraps at (`height(of:)`).
struct WrapCounts {
    struct Key: Hashable {
        let text: String, prefix: String, width: CGFloat, font: NSFont
    }
    private var counts: [Key: Int] = [:]
    /// How many lines were measured, rather than found here.
    private(set) var measured = 0

    /// Limit: forgets everything past 50,000 counts (widths a pane was set to one after another), and measures again.
    mutating func count(_ key: Key, measure: () -> Int) -> Int {
        if let known = counts[key] { return known }
        if counts.count >= 50_000 { counts = [:] }
        measured += 1
        let lines = measure()
        counts[key] = lines
        return lines
    }
}
