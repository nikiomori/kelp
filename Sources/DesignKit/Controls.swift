import AppKit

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
}

@MainActor
extension NSSearchField {
    /// The field that filters a list: small, in the row font, which follows Text size, and filtering as it's typed in.
    /// One given a width of its own is `Metrics.searchField` wide.
    public static func filter(placeholder: String) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.controlSize = .small
        field.font = .ui(TextSize.row)
        field.sendsSearchStringImmediately = true
        return field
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
