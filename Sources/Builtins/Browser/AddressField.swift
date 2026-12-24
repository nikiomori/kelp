import AppKit
import DesignKit

/// The address bar's field, with a control at its trailing end inside it (the key, `PasswordKey`). The text and the
/// field editor stop short of the control while it shows.
final class AddressField: NSTextField {
    override static var cellClass: AnyClass? {
        get { Cell.self }
        set {}
    }
    private(set) var accessory: NSView?
    /// The whole address, which comes for editing in place of the short one shown.
    var whole: (() -> String?)?

    /// The menu of the address while it isn't edited.
    var items: (() -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        currentEditor() == nil ? items?() ?? super.menu(for: event) : super.menu(for: event)
    }

    override func becomeFirstResponder() -> Bool {
        if let whole = whole?() { stringValue = whole }
        return super.becomeFirstResponder()
    }
    /// The first click chooses the whole address, as in other browsers.
    override func mouseDown(with event: NSEvent) {
        guard whole != nil, currentEditor() == nil else { return super.mouseDown(with: event) }
        selectText(nil)
    }

    /// Puts `view` at the field's trailing end.
    func hold(_ view: NSView) {
        accessory = view
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.gapTight),
            view.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        fitAccessory()
    }

    /// Makes room for the control as it shows, hides or changes its width.
    func fitAccessory() {
        let room = accessory.map { $0.isHidden ? 0 : $0.fittingSize.width + Metrics.gapTight } ?? 0
        guard let cell = cell as? Cell, cell.trailing != room else { return }
        cell.trailing = room
        if let editor = currentEditor() as? NSTextView, let clip = editor.enclosingScrollView ?? editor.superview {
            clip.frame = cell.drawingRect(forBounds: bounds)
        }
        needsDisplay = true
    }

    final class Cell: NSTextFieldCell {
        var trailing: CGFloat = 0
        override func drawingRect(forBounds rect: NSRect) -> NSRect {   // the text's and the field editor's frame
            var rect = super.drawingRect(forBounds: rect)
            rect.size.width = max(0, rect.width - trailing)
            return rect
        }
    }
}
