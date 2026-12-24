// Typing over a name where it stands, in the browser's list.
import AppKit

/// Return or a click elsewhere keeps what is typed, Escape the name it had.
@MainActor
final class NameEditor: NSObject, NSTextFieldDelegate {
    private let label: NSTextField, before: String, done: (String?) -> Void
    private var ended = false

    /// `done` gets what was typed, "" for nothing, or nil when the name stays as it was.
    init(_ label: NSTextField, done: @escaping (String?) -> Void) {
        (self.label, self.done, before) = (label, done, label.stringValue)
        super.init()
        (label.isEditable, label.isSelectable, label.drawsBackground) = (true, true, true)
        label.delegate = self
        label.window?.makeFirstResponder(label)
        label.currentEditor()?.selectAll(nil)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.cancelOperation) else { return false }
        label.stringValue = before
        label.window?.makeFirstResponder(nil)
        return true
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        guard !ended else { return }
        ended = true
        (label.isEditable, label.isSelectable, label.drawsBackground) = (false, false, false)
        let name = label.stringValue.trimmingCharacters(in: .whitespaces)
        label.stringValue = name.isEmpty ? before : name
        done(name == before ? nil : name)
    }
    /// While it's edited, the name takes the mouse.
    func hit(_ point: NSPoint, in row: NSView) -> NSView? {
        let at = row.superview.map { label.convert(point, from: $0) } ?? point
        return label.bounds.contains(at) ? label.hitTest(row.convert(point, from: row.superview)) : nil
    }
}
