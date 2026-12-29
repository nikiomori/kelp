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
    /// Without a frame: the site and the page's name in the row over a page in the browser.
    var isPlain = false {
        didSet {
            (isBezeled, drawsBackground, focusRingType) = (!isPlain, !isPlain, isPlain ? .none : .default)
            if !isPlain { (bezelStyle, whole) = (.roundedBezel, nil) }
        }
    }

    /// The menu of the address while it isn't edited.
    var items: (() -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        currentEditor() == nil ? items?() ?? super.menu(for: event) : super.menu(for: event)
    }

    /// Called as the user begins to type an address, and as they are done.
    var onTyping: (Bool) -> Void = { _ in }
    override func becomeFirstResponder() -> Bool {
        if let whole = whole?() { stringValue = whole }
        onTyping(true)
        let isEdited = super.becomeFirstResponder()
        if !isEdited { onTyping(false) }
        return isEdited
    }
    /// AppKit ends the editing it has just begun, and begins it again.
    override func selectText(_ sender: Any?) {
        super.selectText(sender)
        onTyping(currentEditor() != nil)
    }
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onTyping(false)
    }
    @discardableResult override func abortEditing() -> Bool {
        defer { onTyping(false) }
        return super.abortEditing()
    }
    /// Where it is held while it isn't edited.
    private var pressed: NSEvent?
    /// The first click chooses the whole address, as in other browsers.
    override func mouseDown(with event: NSEvent) {
        guard whole != nil, currentEditor() == nil else { return super.mouseDown(with: event) }
        pressed = event
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed != nil else { return super.mouseUp(with: event) }
        pressed = nil
        selectText(nil)
    }
    /// At the top of a window it is most of what the window can be held by, so a drag on it moves the window.
    override func mouseDragged(with event: NSEvent) {
        guard let from = pressed, let window else { return super.mouseDragged(with: event) }
        let now = event.locationInWindow, start = from.locationInWindow
        guard hypot(now.x - start.x, now.y - start.y) >= Metrics.gapTight,
            start.y > window.frame.height - Metrics.titleBar - Metrics.gapWide   // the page's card has it so far down
        else { return }
        pressed = nil
        window.performDrag(with: from)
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
