import AppKit
import DesignKit
import Markdown

/// A field for words to an agent (the empty workspace's first task, a chat Kelp draws): it grows with the text up to
/// six lines, or to `most`, and then scrolls, ↩ sends them and ⇧↩ goes to a new line, which goes on with a list.
@MainActor
package final class StartPrompt: NSView, NSTextViewDelegate {
    private static let mostLines: CGFloat = 6
    /// How high it may grow. nil for six lines.
    package var most: CGFloat? { didSet { if most != oldValue { fit() } } }
    private let text = Text(usingTextLayoutManager: false)   // TextKit 1: on macOS 26 a default one leaves `usedRect` empty
    private let scroll = NSScrollView()
    private let hint = NSTextField(labelWithString: ""), after = NSTextField(labelWithString: "")
    private lazy var afterStart = after.leadingAnchor.constraint(equalTo: leadingAnchor)
    private lazy var height = scroll.heightAnchor.constraint(equalToConstant: Self.firstHeight)
    private static let firstHeight: CGFloat = 20   // before the text is first measured
    package var onReturn: ((String) -> Void)?
    /// ⌘↩, when it means something of its own.
    package var onReturnNow: (() -> Void)? {
        get { text.onReturnNow }
        set { text.onReturnNow = newValue }
    }
    /// What's typed, as it changes.
    package var onChange: ((String) -> Void)?
    /// Called when the field comes on screen: only then can it take the keyboard.
    package var onWindow: (() -> Void)?
    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }
    /// Answers a key's command (↑, ⎋) before the text does; true when it did.
    package var onCommand: ((Selector) -> Bool)?
    /// Answers a character typed into the empty field (an answer's number); true when it did.
    package var onFirst: ((String) -> Bool)?
    /// Takes what is pasted before the text does (files, an image); true when it did. Drops then go to the view behind.
    package var onPaste: ((NSPasteboard) -> Bool)? {
        get { text.onPaste }
        set {
            text.onPaste = newValue
            text.updateDragTypeRegistration()
        }
    }
    /// Where the caret is, in UTF-16 units; the end of what is selected.
    package var caret: Int {
        get { NSMaxRange(text.selectedRange()) }
        set { text.setSelectedRange(NSRange(location: min(newValue, (text.string as NSString).length), length: 0)) }
    }
    /// Puts `words` in the place of `range`, as if typed there, so ⌘Z takes them back.
    package func replace(_ range: NSRange, with words: String) { text.insertText(words, replacementRange: range) }
    /// Has ⌘Z call `undo`, in its turn among what is typed, until the text is set from outside.
    package func onUndo(_ undo: @escaping @MainActor () -> Void) {
        steps.registerUndo(withTarget: self) { _ in undo() }
    }
    /// Puts `words` after what's there, on from it with `gap`, as if typed.
    package func append(_ words: String, after gap: String) {
        replace(NSRange(location: value.utf16.count, length: 0), with: (value.isEmpty ? "" : gap) + words)
    }
    /// Puts `words` where the caret is, in the place of what is selected, as if typed.
    package func type(_ words: String) { replace(text.selectedRange(), with: words) }
    /// Where the words heard last are, which the next take the place of until they are final.
    private var heard: NSRange?
    /// The text changes by what is heard, and not by hand.
    package private(set) var isHearing = false
    /// Puts words that are being said where the caret is. ⌘Z takes back the final ones, and knows of no others.
    package func hear(_ words: String, isFinal: Bool) {
        isHearing = true
        defer { isHearing = false }
        let at = heard ?? NSRange(location: caret, length: 0),
            before = (text.string as NSString).substring(to: at.location)
        var words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = before.last, !last.isWhitespace, words.first.map(Self.followsSpace) == true {
            words = " " + words
        }
        steps.disableUndoRegistration()
        replace(at, with: isFinal ? "" : words)
        steps.enableUndoRegistration()
        heard = isFinal ? nil : NSRange(location: at.location, length: words.utf16.count)
        if isFinal, !words.isEmpty { replace(NSRange(location: at.location, length: 0), with: words) }
    }
    /// Chinese and Japanese have no spaces between words.
    private static func followsSpace(_ letter: Character) -> Bool {
        guard let scalar = letter.unicodeScalars.first else { return false }
        return !scalar.properties.isIdeographic && !(0x3040...0x30FF).contains(scalar.value) && !letter.isPunctuation
    }
    /// Grey words after the one line typed: what can follow it.
    package var tail: String {
        get { after.stringValue }
        set {
            after.stringValue = newValue
            after.isHidden = newValue.isEmpty   // or VoiceOver stops at a text without words
            guard !newValue.isEmpty, let font = text.font else { return }
            afterStart.constant = (text.string as NSString).size(withAttributes: [.font: font]).width
        }
    }
    /// The words shown while the field is empty.
    package var placeholder: String {
        get { hint.stringValue }
        set { hint.stringValue = newValue }
    }
    /// Whether the text has the keyboard (true) or lost it, for the box round it to show it as a field shows focus.
    package var onFocus: ((Bool) -> Void)? {
        get { text.onFocus }
        set { text.onFocus = newValue }
    }

    package var value: String {
        get { text.string }
        set {
            text.string = newValue
            steps.removeAllActions()   // of words that are gone: AppKit would fail at the first of them
            changed()
        }
    }
    /// Whether a paste is more than words: one of a few lines is as good as typed.
    package nonisolated static func isMuch(_ text: String) -> Bool {
        text.count > 800 || text.count(where: \.isNewline) > 2
    }

    /// The size of its text, at the chrome's normal one.
    package var size: CGFloat {
        didSet {
            guard size != oldValue else { return }
            let font = NSFont.ui(size)
            for label in [hint, after] { label.font = font }
            text.font = font
            fit()
        }
    }

    package init(placeholder: String, accessibilityLabel: String, size: CGFloat = TextSize.heading) {
        self.size = size
        super.init(frame: .zero)
        let font = NSFont.ui(size)
        text.plain(font: font, inset: .zero)
        text.drawsBackground = false
        text.textContainer?.lineFragmentPadding = 0
        text.delegate = self
        text.setAccessibilityLabel(accessibilityLabel)
        scroll.documentView = text
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        hint.stringValue = placeholder
        after.isHidden = true
        for label in [hint, after] {
            label.font = font
            label.textColor = .secondaryLabelColor   // the page's grey ink, as its names
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        pin(scroll)
        for label in [hint, after] {
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        NSLayoutConstraint.activate([
            height, hint.leadingAnchor.constraint(equalTo: leadingAnchor),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            hint.topAnchor.constraint(equalTo: topAnchor), afterStart,
            after.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            after.topAnchor.constraint(equalTo: topAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Sets the text's width outright. Left to follow the view, the text container can stay at the zero width it was
    /// made with, and then every character takes a row.
    package override func layout() {
        super.layout()
        text.frame.size.width = bounds.width
        text.textContainer?.size = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
        fit()
    }

    /// Focuses the field with the caret at the end, after what's there, or where it was. Nothing stays selected: the
    /// next letter would take its place.
    package func focus(atEnd: Bool = true) {
        window?.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: atEnd ? (text.string as NSString).length : caret, length: 0))
    }

    /// A click on the grey words is one in the text under them: they would take it and do nothing.
    package override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === hint || hit === after ? text : hit
    }

    /// Its own steps for ⌘Z, which go with it: the window would keep them, and one of a field that's gone ends the app.
    private let steps = UndoManager()
    package func undoManager(for view: NSTextView) -> UndoManager? { steps }

    package func textDidChange(_ notification: Notification) { changed() }

    private func changed() {
        if !isHearing, heard != nil {
            heard = nil
            steps.removeAllActions()   // they know nothing of the words heard, so they may be for other places
        }
        hint.isHidden = !text.string.isEmpty
        onChange?(text.string)
        fit()
    }

    private func fit() {
        guard let lm = text.layoutManager, let tc = text.textContainer, let font = text.font else { return }
        lm.ensureLayout(for: tc)
        let line = lm.defaultLineHeight(for: font), rows = text.string.utf16.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        let used = max(lm.usedRect(for: tc).height, CGFloat(rows) * line)   // the lines typed, however it's laid out
        height.constant = min(ceil(used), most ?? ceil(line * Self.mostLines))
    }

    package func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString new: String?) -> Bool
    {
        isHearing || !(text.string.isEmpty && new.map { onFirst?($0) == true } == true)
    }

    package func textView(_ view: NSTextView, doCommandBy sel: Selector) -> Bool {
        if onCommand?(sel) == true { return true }
        switch sel {
        case #selector(NSResponder.insertNewline(_:)) where !text.shiftHeld:
            if !text.isHeld { onReturn?(view.string) }   // the words went at the first, and the rest would answer more
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
            #selector(NSResponder.insertLineBreak(_:)):
            newLine()
        default: return false
        }
        return true
    }

    /// Goes to a new line, which goes on with the list the caret is in. An item without words ends it.
    private func newLine() {
        let all = text.string as NSString, at = text.selectedRange()
        let line = all.lineRange(for: NSRange(location: at.location, length: 0))
        let words = all.substring(with: line).trimmingCharacters(in: .newlines)
        guard let mark = words.prefixMatch(of: /[ \t]*(?:[-*]|\d{1,3}\.)[ \t]+(?:\[[ xX]\][ \t]+)?/)?.output,
            at.location >= line.location + mark.utf16.count, let next = PageWriter.next(String(mark))
        else { return text.insertNewlineIgnoringFieldEditor(nil) }
        if mark.endIndex == words.endIndex {
            replace(NSRange(location: line.location, length: words.utf16.count), with: "")
        } else {
            type("\n" + next)
        }
    }

    /// Return and ⇧Return reach the delegate as the same command, so the text view notes whether Shift was held.
    /// It also notes a key held down, which repeats.
    private final class Text: NSTextView {
        var shiftHeld = false, isHeld = false
        private var isNow = false   // ⌘↩, while it is the input method's
        var onFocus: ((Bool) -> Void)?
        var onPaste: ((NSPasteboard) -> Bool)?
        var onReturnNow: (() -> Void)?
        /// ⌘↩, but not while a word is composed: then it is the input method's first, as ↩ is.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard isReturnNow(event), !hasMarkedText(), window?.firstResponder === self else {
                return super.performKeyEquivalent(with: event)
            }
            if !event.isARepeat { onReturnNow?() }   // held down, it sends once, as ↩ does
            return true
        }
        private func isReturnNow(_ event: NSEvent) -> Bool {
            event.type == .keyDown && [36, 76].contains(event.keyCode) && onReturnNow != nil
                && event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
        }
        /// The input method let ⌘↩ through (as a command that means nothing): it sends if the word is whole now.
        override func doCommand(by selector: Selector) {
            guard isNow else { return super.doCommand(by: selector) }
            if !isHeld, !hasMarkedText() { onReturnNow?() }
        }
        /// AppKit tells nobody of a word while it is composed. It is in the field all the same: the grey words would
        /// stay over it, and the message would go without it.
        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: self))
        }
        override func paste(_ sender: Any?) {
            if onPaste?(.general) != true { super.paste(sender) }
        }
        /// A paste and a drop both come through here.
        override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            guard let words = board.words, words != board.string(forType: .string) else {
                return super.readSelection(from: board, type: type)
            }
            insertText(words, replacementRange: selectedRange())
            return true
        }
        /// Plain text turns Paste off for an image alone.
        /// ⌘F looks through what the field stands in (a chat), not through the few words typed here.
        override func performFindPanelAction(_ sender: Any?) {
            finder?.perform(#selector(performFindPanelAction(_:)), with: sender)
        }
        private var finder: NSResponder? {
            sequence(first: self as NSResponder, next: \.nextResponder).dropFirst().first {
                $0.responds(to: #selector(performFindPanelAction(_:)))
            }
        }
        override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            if item.action == #selector(performFindPanelAction(_:)) { return finder != nil }
            if item.action == #selector(paste(_:)), onPaste != nil, NSImage.canInit(with: .general) { return true }
            return super.validateUserInterfaceItem(item)
        }
        override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
            onPaste == nil ? super.acceptableDragTypes : []
        }
        override func becomeFirstResponder() -> Bool {
            let took = super.becomeFirstResponder()
            if took { onFocus?(true) }
            return took
        }
        override func resignFirstResponder() -> Bool {
            let gave = super.resignFirstResponder()
            if gave { onFocus?(false) }
            return gave
        }
        override func keyDown(with event: NSEvent) {
            (shiftHeld, isHeld) = (event.modifierFlags.contains(.shift), event.isARepeat)
            isNow = isReturnNow(event)
            super.keyDown(with: event)
            isNow = false
        }
    }
}
