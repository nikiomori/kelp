import AppKit
import SwiftUI

@MainActor
extension NSButton {
    /// Makes `button` its surface's one primary action: the system's prominent push button, in macOS 26's primary tint
    /// and the accent bezel before it. At most one a surface, and never in a list's row.
    @discardableResult
    public static func primary<Button: NSButton>(_ button: Button) -> Button {
        button.bezelStyle = .push
        if #available(macOS 26, *) {
            button.tintProminence = .primary
        } else {
            button.bezelColor = .controlAccentColor
        }
        return button
    }

    /// A checkbox without a title, for a list's row. `NSButton(checkboxWithTitle:)` makes the same one and measures it
    /// on the way, which takes half a millisecond.
    public static func checkbox() -> NSButton {
        let box = NSButton()
        box.setButtonType(.switch)
        box.title = ""
        box.bezelStyle = .regularSquare
        box.imageScaling = .scaleProportionallyDown
        return box
    }
}

@MainActor
extension NSSearchField {
    /// The field that filters a list: small, in the row font, which follows Text size, and filtering as it's typed in.
    /// One given a width of its own is `Metrics.searchField` wide.
    public static func filter(placeholder: String) -> NSSearchField {
        let field = QuietSearchField()
        field.placeholderString = placeholder
        field.controlSize = .small
        field.font = .ui(TextSize.row)
        field.sendsSearchStringImmediately = true
        return field
    }
}

/// The filter field's look: the resting grey of a control, as the title bar's search has. The system's own ground is
/// near black on a dark panel, a hole in it.
@MainActor
private final class QuietSearchField: NSSearchField {
    override static var cellClass: AnyClass? {
        get { QuietSearchCell.self }
        set {}
    }
}
private final class QuietSearchCell: NSSearchFieldCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        NSColor.fillRest.setFill()
        NSBezierPath(roundedRect: cellFrame, xRadius: cellFrame.height / 2, yRadius: cellFrame.height / 2).fill()
        drawInterior(withFrame: cellFrame, in: controlView)
    }
}

@MainActor
extension NSTextField {
    /// A shortcut's hint beside what it does ("⇧⌘R", a switcher's digit): caption, secondary, digits of one width. It
    /// keeps its width when its line is short of room.
    public static func keyHint(_ keys: String) -> NSTextField {
        let hint = NSTextField(labelWithString: keys)
        hint.font = .uiDigits(TextSize.caption)
        hint.textColor = .secondaryLabelColor
        hint.setContentCompressionResistancePriority(.required, for: .horizontal)
        return hint
    }
}

/// A card's content, held to the card's top leading corner. SwiftUI puts content that isn't its window's size in the
/// middle: with a part coming in animated, all the words jumped to the middle of the card and slid back up.
public struct HeldToTop<Content: View>: View {
    public var content: Content
    public var body: some View {
        // From none, so it is the card's size also while the content is already taller than the card.
        content.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The cards a click or a key opens (`KelpCard`). A click's is transient, closing at a click outside it; one beside
/// what's being typed is semi-transient, so typing in the window under it doesn't close it. A card under the pointer
/// is a `HoverPopover`. None animates under Reduce Motion.
@MainActor
public enum Popover {
    /// A popover showing `content`, which sets its own size and insets (a SwiftUI card).
    public static func make(_ content: NSViewController, behavior: NSPopover.Behavior = .transient) -> NSPopover {
        let popover = KelpCard()
        popover.behavior = behavior
        popover.animates = !Motion.reduced
        popover.contentViewController = content
        return popover
    }

    /// What holds a SwiftUI card's content: the card takes the size the content asks for, and follows it.
    public static func host<Content: View>(_ content: Content) -> NSHostingController<HeldToTop<Content>> {
        let host = NSHostingController(rootView: HeldToTop(content: content))
        host.sizingOptions = .preferredContentSize   // else the card opens at a size from before the layout
        return host
    }

    /// A popover showing `view`, `Metrics.popoverInset` in from its edges.
    public static func make(_ view: NSView, behavior: NSPopover.Behavior = .transient) -> NSPopover {
        let holder = NSView()
        let inset = Metrics.popoverInset
        holder.pin(view, inset: NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset))
        holder.frame.size = holder.fittingSize   // the popover opens at its content's size
        let controller = NSViewController()
        controller.view = holder
        return make(controller, behavior: behavior)
    }
}
