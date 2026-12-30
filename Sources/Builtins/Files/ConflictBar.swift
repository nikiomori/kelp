import AppKit
import DesignKit
import EditorKit

/// The bar over a file with merge conflicts, or with lines that the user and an agent both changed (`SameFile`). It
/// says which one the caret is at, steps to the others, and offers Accept Current / Incoming / Both for a conflict, or
/// Keep Mine / Use Disk / Keep Both, each as one undoable edit. The bar hides once none is left. Staging the file in
/// Source Control marks a merge conflict resolved.
@MainActor
final class ConflictBar {
    /// Empty until the file has a conflict, which most never do: every file that opened waited for its buttons.
    let bar = NSView()
    private lazy var content: Bar = {
        let icon = NSImageView(image: NSImage.symbol("arrow.triangle.merge"))
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = .needsYou
        return Bar.content([icon, label], [steps] + choices, stretching: label)
    }()
    /// The three buttons, named for the conflict the caret is at (`caretMoved`).
    private lazy var choices: [TextButton] = zip(Self.accepts, [.current, .incoming, .both] as [MergeConflict.Keep])
        .map { title, keep in TextButton(title) { [weak self] in self?.accept(keep) } }
    private static let accepts = [
        String(localized: "Accept Current"), String(localized: "Accept Incoming"), String(localized: "Accept Both")
    ]
    private static let keeps = [
        String(localized: "Keep Mine"), String(localized: "Use Disk"), String(localized: "Keep Both")
    ]
    /// The bar's state, which keeps its room in a narrow pane before the buttons do.
    private lazy var label: NSTextField = {
        let label = NSTextField.label("", font: .ui(TextSize.row))
        label.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        return label
    }()
    /// ↑ ↓ to the previous and next conflict, as every bar steps through what it found.
    private lazy var steps: NSSegmentedControl = NSSegmentedControl.steps(
        previous: String(localized: "Previous Conflict"), next: String(localized: "Next Conflict"), target: stepping,
        action: #selector(ClosureTarget.fire))
    /// The steps' target, kept here because a control holds its target weakly.
    private lazy var stepping: ClosureTarget = ClosureTarget { [weak self] in
        guard let self else { return }
        step(steps.selectedSegment == 1 ? 1 : -1)
    }
    private weak var editor: CodeEditor?
    private var conflicts: [MergeConflict] = []

    init(editor: CodeEditor) {
        self.editor = editor
        bar.isHidden = true
        refresh()
    }

    /// Reads the conflicts again, after an edit or when the file is read again from disk.
    func refresh() {
        conflicts = editor.map { MergeConflict.all(in: $0.text) } ?? []
        if bar.isHidden != conflicts.isEmpty {
            if content.superview == nil { bar.pin(content) }
            // The last Accept takes it away as a dissolve over the tab, the code moving with it, not in one frame.
            bar.superview?.crossfade(conflicts.isEmpty ? Motion.fast : Motion.base)
            bar.isHidden = conflicts.isEmpty
        }
        // Tints the current side with its <<<<<<< line, and the incoming side with its >>>>>>> line. A diff3 base
        // between the two stays plain.
        editor?.tint(
            conflicts.flatMap {
                [
                    (
                        NSRange(location: $0.whole.location, length: NSMaxRange($0.current) - $0.whole.location),
                        .diffAdded
                    ),
                    (
                        NSRange(location: $0.incoming.location, length: NSMaxRange($0.whole) - $0.incoming.location),
                        .conflictIncoming
                    )
                ]
            })
        caretMoved()
    }

    /// Called after a keystroke. It reads the conflicts again only when there are conflicts to follow, or when the edit
    /// could have made a marker line, because otherwise each keystroke would read all of a 5 MB file.
    func edited(_ edit: [CodeEditor.EditPiece]?) {
        guard conflicts.isEmpty, let edit, let editor else { return refresh() }
        let text = editor.string
        var shift = 0   // what the pieces above added, as they run from the bottom
        for piece in edit.reversed() {
            if Self.couldMark(piece, in: text, at: piece.location + shift) { return refresh() }
            shift += piece.inserted.utf16.count - piece.removed.utf16.count
        }
    }

    /// Returns whether one piece of an edit, now at `location` of `text`, could have made a marker line: a marker's
    /// character or a line break in what it took out or put in, or, within a line's first eight characters (they tell
    /// a marker), a line that now reads as one.
    static func couldMark(_ piece: CodeEditor.EditPiece, in text: NSString, at location: Int) -> Bool {
        if [piece.removed, piece.inserted].contains(where: { $0.contains { $0.isNewline || "<|=>".contains($0) } }) {
            return true
        }
        guard piece.column <= 8 else { return false }
        guard location <= text.length else { return true }   // the edit isn't where it says: read it all
        return MergeConflict.marker(text, text.lineRange(for: NSRange(location: location, length: 0))) != nil
    }

    /// Updates the label and the buttons to the conflict the caret is at, counted among its own kind.
    func caretMoved() {
        guard !conflicts.isEmpty else { return }
        let index = current, here = conflicts[index]
        let place = conflicts[...index].count { $0.unsaved == here.unsaved }
        let count = conflicts.count { $0.unsaved == here.unsaved }
        label.stringValue =
            if !here.unsaved {
                String(localized: "Merge conflict \(place) of \(count)")
            } else if let agent = here.agent {
                String(localized: "Changed by you and \(agent) · \(place) of \(count)")
            } else {
                String(localized: "Changed by you and on disk · \(place) of \(count)")
            }
        for (button, title) in zip(choices, here.unsaved ? Self.keeps : Self.accepts) where button.title != title {
            button.title = title
        }
    }

    /// Says `words` in place of the label, to VoiceOver too, until the caret moves.
    func say(_ words: String) {
        label.stringValue = words
        guard let window = bar.window else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// The index of the conflict the caret is in, else of the next one after the caret, else of the first.
    private var current: Int {
        let caret = editor?.selectedRange.location ?? 0
        return conflicts.firstIndex { NSMaxRange($0.whole) > caret } ?? 0
    }

    /// Resolves the conflict the caret is at, keeping `keep`.
    func accept(_ keep: MergeConflict.Keep) {
        guard let editor, !conflicts.isEmpty else { return }
        let conflict = conflicts[current]
        editor.apply(
            text: conflict.resolving(editor.text, keeping: keep),
            selection: NSRange(location: conflict.whole.location, length: 0))
        refresh()
        if !conflicts.isEmpty { show(current) }
    }

    /// Goes to the next conflict (`by` 1) or the previous one (-1), round the ends.
    func step(_ by: Int) {
        guard !conflicts.isEmpty else { return }
        let caret = editor?.selectedRange.location ?? 0
        let here = conflicts.firstIndex { NSLocationInRange(caret, $0.whole) }
        let next =
            by > 0
            ? (here.map { $0 + 1 } ?? conflicts.firstIndex { $0.whole.location > caret } ?? 0)
            : (here.map { $0 - 1 } ?? (conflicts.lastIndex { NSMaxRange($0.whole) <= caret } ?? conflicts.count - 1))
        show((next + conflicts.count) % conflicts.count)
    }

    private func show(_ index: Int) {
        guard let editor else { return }
        let start = conflicts[index].whole.location
        // Counted in UTF-16: the two characters of a Windows line's end are one `Character`, which isn't "\n".
        let line = editor.string.substring(to: start).utf16.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        editor.goTo(line: line)
        caretMoved()
        editor.focus()
    }
}
