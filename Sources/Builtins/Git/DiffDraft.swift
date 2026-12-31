import AppKit
import Core
import DesignKit
import KelpKit

/// A comment being written: where it goes and its field. It is kept while the diff is read again (an agent at work).
@MainActor
struct CommentDraft {
    var file: String, start: Int, end: Int, quote: String, side: String?
    let field = NSTextField(wrappingLabelWithString: "")
    /// The comment's card, made once. A new read of the diff moves this card, so what's typed and the caret stay.
    var card: NSView?
}

/// The review's comments: those saved (on this diff's commit), the one being written, and the open ones the user left
/// out of Send to Agent (`DiffFindings`).
@MainActor
struct ReviewNotes {
    var saved: [DiffComment] = []
    var draft: CommentDraft?
    var skipped: Set<String> = []
}

/// A comment is written in a card right under its line, as on GitHub. The Comment button, or the "+" beside a line
/// under the pointer, opens the card; ⌘↩ saves the comment, and Esc puts the card away.
extension DiffViewController {
    /// Where a line's code starts, past its numbers. What goes under a line (a card, unchanged lines) starts there too.
    static let codeIndent = Metrics.diffNumber + 2 * Metrics.inset
    /// The commit on screen when the diff is a past commit's, because a comment there is on that commit, not on the
    /// folder's HEAD.
    var shownCommit: String? {
        if let single { return single.source == .commit ? single.commit : nil }
        return sourcePicked == .commit ? commitHash : nil
    }

    /// The height of the card's field: two lines, and more as the text wraps. The card's row holds the field and the
    /// buttons.
    static let draftField: CGFloat = 44
    static var draftHeight: CGFloat { draftField + Metrics.control + Metrics.gap + 2 * (Metrics.gapWide + cardGap) }
    /// The room over and under a card, inside its row.
    static let cardGap = Metrics.gapTight

    /// A card under a line, where the code starts and no wider than reads well.
    func card(_ content: NSView) -> (row: NSView, card: FillStack) {
        let row = NSView(), card = FillStack()
        card.fill = .fillRest
        card.layer?.cornerRadius = Metrics.radiusMD
        card.layer?.cornerCurve = .continuous
        card.pin(
            content,
            inset: NSEdgeInsets(
                top: Metrics.gapWide, left: Metrics.chatGap, bottom: Metrics.gapWide, right: Metrics.chatGap))
        card.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: row.topAnchor, constant: Self.cardGap),
            card.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -Self.cardGap),
            card.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: Self.codeIndent),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: Metrics.commentCard),
            card.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -Metrics.gapWide),
            card.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -Metrics.gapWide).withPriority(
                .init(490))
        ])
        return (row, card)
    }

    /// Opens a card under the last of the selected lines (or under `row` alone).
    func openDraft(at row: Int? = nil) {
        if let row { table.selectRowIndexes([row], byExtendingSelection: false) }
        // A comment covers one file and one side's numbers, because a range across two files, or from an old line
        // to a new one, names lines that aren't the ones quoted.
        let shown = table.selectedRowIndexes.compactMap { shownLine($0) }
        if shown.isEmpty, let whole = table.selectedRowIndexes.lazy.compactMap({ self.wholeRow($0) }).first {
            return write(
                CommentDraft(file: whole.path, start: 0, end: 0, quote: whole.quote, side: nil),
                hint: String(localized: "Comment for the agent on \(whole.name)"))
        }
        guard let file = shown.first?.0 else {
            NSSound.beep()
            return
        }
        let lines = shown.filter { $0.0 == file }.map(\.1), removed = lines.allSatisfy { $0.newLine == nil }
        let numbers = lines.compactMap { removed ? $0.oldLine : $0.newLine }
        guard let first = numbers.min(), let last = numbers.max() else {
            NSSound.beep()
            return
        }
        write(
            CommentDraft(
                file: file, start: first, end: last, quote: lines.map(\.text).joined(separator: "\n"),
                side: removed ? "old" : nil),
            hint: String(
                localized: "Comment for the agent on \(file):\(String(first))\(first == last ? "" : "-\(last)")"))
    }

    /// Puts `newDraft`'s card in place of the one open, ready to type in.
    private func write(_ newDraft: CommentDraft, hint: String) {
        closeDraft()
        newDraft.field.isEditable = true
        newDraft.field.isBordered = true
        newDraft.field.drawsBackground = true
        newDraft.field.font = .ui(TextSize.body)
        newDraft.field.placeholderString = hint
        notes.draft = newDraft
        placeDraft()
        table.reloadData()
        // The field takes the keys only once it's in the window, and under a tall picture the card may be out of sight.
        if let row = rows.firstIndex(of: .draft) { table.scrollRowToVisible(row) }
        table.layoutSubtreeIfNeeded()
        view.window?.makeFirstResponder(newDraft.field)
    }

    /// Puts the card's row under its line (and under the comments already there), wherever a new read of the diff put
    /// the line.
    func placeDraft() {
        rows.removeAll { $0 == .draft }
        guard let draft = notes.draft else { return }
        guard
            let at = rows.indices.last(where: { row in
                if draft.end == 0 {
                    return wholeRow(row).map { $0.path == draft.file && $0.quote == draft.quote } ?? false
                }
                guard let (path, l) = shownLine(row) else { return false }
                return path == draft.file
                    && (draft.side == "old" ? l.newLine == nil && l.oldLine == draft.end : l.newLine == draft.end)
            })
        else { return }
        var index = at + 1
        while index < rows.count, case .comment = rows[index] { index += 1 }
        rows.insert(.draft, at: index)
    }

    func draftCard() -> NSView {
        guard let draft = notes.draft else { return NSView() }
        if let existing = draft.card { return existing }
        let cancel = ClosureButton(title: String(localized: "Cancel")) { [weak self] in self?.closeDraft() }
        cancel.keyEquivalent = "\u{1b}"
        let save = ClosureButton(title: String(localized: "Comment")) { [weak self] in self?.saveDraft() }
        save.keyEquivalent = "\r"
        save.keyEquivalentModifierMask = .command
        save.toolTip = String(localized: "Comment (⌘↩)")
        for button in [cancel, save] {
            button.bezelStyle = .push
            button.controlSize = .small
        }
        let buttons = NSStackView(views: [NSView(), cancel, save])
        let writing = NSStackView(views: [draft.field, buttons])
        writing.orientation = .vertical
        writing.spacing = Metrics.gap
        let row = card(writing).row
        NSLayoutConstraint.activate([
            draft.field.widthAnchor.constraint(equalTo: writing.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: writing.widthAnchor),
            draft.field.heightAnchor.constraint(equalToConstant: Self.draftField)
        ])
        notes.draft?.card = row
        return row
    }

    /// Reloads the table while the comment being typed keeps the keys (Space there types a space, not a comment's box).
    func reloadKeepingDraft() {
        let typing = notes.draft.map { d in view.window?.firstResponder === d.field.currentEditor() } ?? false
        table.reloadData()
        guard typing, let field = notes.draft?.field else { return }
        view.window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    func closeDraft() {
        guard notes.draft != nil else { return }
        notes.draft = nil
        placeDraft()
        table.reloadData()
        view.window?.makeFirstResponder(table)
    }

    func saveDraft() {
        guard let wid = worktreeId, let draft = notes.draft else { return }
        let text = draft.field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            NSSound.beep()
            return
        }
        Task {
            guard
                await app.call(
                    CommentAdd(
                        id: wid, file: draft.file, start: draft.start, end: draft.end, quote: draft.quote, text: text,
                        side: draft.side,
                        commit: shownCommit)) != nil
            else { return }
            closeDraft()
            await load()
        }
    }
}

/// A line of the diff, a picture or a package. It shows a "+" at its start under the pointer, which starts a comment
/// on it.
final class DiffLineRowView: NSTableRowView {
    var onPlus: (() -> Void)?
    /// A picture's row is tall, so its "+" is at the top, and what's selected gets a ring rather than a fill behind it.
    var isPicture = false
    var isPackage = false   // of a lock file
    /// What the "+" of a package's row stands in place of: its letter.
    var letter: NSView? {
        subviews.lazy.compactMap { ($0 as? NSStackView)?.arrangedSubviews.first as? GitLetter }.first
    }
    /// Made when the pointer first comes: a row is made for every line that scrolls by, and few are pointed at.
    private var plus: IconButton?
    private func makePlus() -> IconButton {
        let tip =
            isPicture
            ? String(localized: "Comment on This Picture")
            : isPackage ? String(localized: "Comment on This Package") : String(localized: "Comment on This Line")
        let button = IconButton(.symbol("plus"), tip: tip) { [weak self] in self?.onPlus?() }
        addSubview(button)
        plus = button
        placePlus()
        return button
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        trackPointer(.activeInActiveApp)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) {
        if onPlus != nil { (plus ?? makePlus()).isHidden = false }
        showButtons(true)
        letter?.alphaValue = onPlus == nil ? 1 : 0   // hidden, it would give up its place in the row
    }
    override func mouseExited(with event: NSEvent) {
        plus?.isHidden = true
        letter?.alphaValue = 1
        showButtons(false)
    }
    private func showButtons(_ shown: Bool) {
        func show(in view: NSView) {
            for part in view.subviews {
                if let buttons = part as? HoverStack { buttons.show(shown) } else { show(in: part) }
            }
        }
        show(in: self)
    }
    override func layout() {
        super.layout()
        placePlus()
    }
    private func placePlus() {
        let size = Metrics.iconButton
        plus?.frame = NSRect(
            x: letter == nil ? 0 : Metrics.gapWide + Metrics.gapTight,
            y: isPicture ? PicturePlan.top : (bounds.height - size) / 2, width: size, height: size)
    }
    override func drawSelection(in dirtyRect: NSRect) {
        guard isPicture else { return super.drawSelection(in: dirtyRect) }
        NSColor.controlAccentColor.setStroke()
        let inset = Metrics.strokeBold
        let ring = NSBezierPath(
            roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: Metrics.radiusSM, yRadius: Metrics.radiusSM)
        ring.lineWidth = Metrics.strokeBold
        ring.stroke()
    }
}
