import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// "What needs doing?" over the lists. What is typed goes to the agent that manages the goals, as in the chat with it.
struct NewGoal: View {
    let field: OverviewField
    var body: some View {
        Host(field: field).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Metrics.inset).frame(minHeight: TextSize.of(Metrics.rowMenu))
            .groupCard().fieldBox()
    }

    private struct Host: NSViewRepresentable {
        let field: OverviewField
        func makeNSView(context: Context) -> OverviewField { field }
        func updateNSView(_ view: OverviewField, context: Context) {}
    }
}

/// Where what needs doing is typed. ↩ sends it.
@MainActor
final class OverviewField: NSView, NSTextFieldDelegate {
    private let input = NSTextField()
    private var wantsFocus = false
    /// Where it was typed in when it was taken out of its place. In a narrow page another question on the stage draws
    /// the lists anew, this field with them, and the typing goes on.
    private var typed: NSRange?
    var onSend: ((String) -> Void)?
    var text: String {
        get { input.stringValue }
        set { input.stringValue = newValue }
    }
    /// True while what was typed is being handed over.
    var sending = false { didSet { input.isEditable = !sending } }

    init() {
        super.init(frame: .zero)
        let font = NSFont.ui(TextSize.body), hint = String(localized: "What needs doing?")
        input.font = font
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.placeholderAttributedString = NSAttributedString(
            string: hint, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        input.setAccessibilityLabel(hint)
        input.cell?.isScrollable = true
        input.cell?.wraps = false
        input.delegate = self
        // The words have the room there is. Without this a field that can't be edited, as while it sends, is as wide as
        // its text.
        input.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        input.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pin(input)
        setContentHuggingPriority(.required, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Types here, at once or as soon as the page shows the field.
    func focus() {
        wantsFocus = window == nil
        window?.makeFirstResponder(input)
    }
    override func viewWillMove(toSuperview place: NSView?) {
        super.viewWillMove(toSuperview: place)
        guard let editor = input.currentEditor() else { return }
        typed = editor.selectedRange
        input.validateEditing()   // the words are only its editor's until then, and that stays behind
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        defer { typed = nil }
        if wantsFocus { return focus() }
        // Unless the user types elsewhere by now.
        guard let typed, (window.firstResponder as? NSTextView)?.isEditable != true else { return }
        focus()
        input.currentEditor()?.selectedRange = typed
    }

    /// Whether it has the keyboard, in the window's field editor.
    var isTyping: Bool { input.currentEditor() != nil }

    func submit() { if !text.allSatisfy(\.isWhitespace) { onSend?(text) } }

    /// A click anywhere on the line types in it.
    override func mouseDown(with event: NSEvent) { focus() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
        submit()
        return true
    }
}
