import AppKit
import DesignKit

// The rows of a tree of files, which the Files panel and a server's page draw alike.

/// Finder's keys in the tree: Space previews, ↩ renames, ⌘↓ opens, ⌘⌫ moves to the Trash.
package final class FilesOutline: ListOutlineView {
    package var onSpace: (() -> Void)?, onReturn: (() -> Void)?, onDelete: (() -> Void)?, onOpen: (() -> Void)?
    override package func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, mods) {
        case (49, []): onSpace?()
        case (36, []), (76, []): onReturn?()
        case (51, .command): onDelete?()
        case (125, .command): onOpen?()
        default: super.keyDown(with: event)
        }
    }
}

/// The row for a file or folder: its icon, its name, the size of a big one, and git's status letter (a dot on a folder
/// that holds a change). It is made once, and `show` sets everything it shows, because the outline reuses rows it set
/// aside. It tells `onHover` when the pointer comes and goes, for the file's card.
/// On a server, a small lock stands in the letter's column on what the user signed in there can't open.
package final class FileRowCell: NSTableCellView, Hoverable {
    package static let id = NSUserInterfaceItemIdentifier("files.row")
    private let name = NSTextField(labelWithString: ""), icon = NSImageView(), badge = GitLetter()
    /// The mark of a folder with changes inside: the changed `Dot`, in place of the letter a file has.
    package static let changesDot = "●"
    private let dot = Dot()
    private let lock = NSImageView()
    private let size = NSTextField.label("", font: .uiDigits(TextSize.caption), color: .secondaryLabelColor)
    /// The name's room up to the size, with a gap only while there is a size.
    private lazy var beforeSize = name.trailingAnchor.constraint(lessThanOrEqualTo: size.leadingAnchor)
    package var onHover: (Bool) -> Void = { _ in }
    package func setHover(_ on: Bool) { onHover(on) }

    package init() {
        super.init(frame: .zero)
        identifier = Self.id
        name.lineBreakMode = .byTruncatingMiddle
        // The name gives way, not its git letter.
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.font = .ui(TextSize.row)
        // The size stays whole; the name gives way first.
        size.setContentCompressionResistancePriority(.required, for: .horizontal)
        size.setContentHuggingPriority(.required, for: .horizontal)
        for subview in [icon, name, size, badge, dot, lock] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        lock.image = .symbol("lock", String(localized: "You can’t open it"))
        lock.symbolConfiguration = .chrome(Metrics.iconTiny)
        lock.contentTintColor = .secondaryLabelColor
        textField = name
        imageView = icon
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            icon.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Metrics.gap),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            badge.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 4),
            size.trailingAnchor.constraint(equalTo: badge.leadingAnchor, constant: -Metrics.gapTight),
            size.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor), beforeSize,
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.inset),
            badge.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            lock.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            lock.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows a row. `dimmed` is for what git ignores, which is drawn dimmed as VS Code does.
    package func show(
        _ text: String, icon image: NSImage, badge mark: (String, NSColor)?, dimmed: Bool, size bytes: String? = nil,
        locked: Bool = false
    ) {
        name.stringValue = text
        size.stringValue = bytes ?? ""
        beforeSize.constant = bytes == nil ? 0 : -Metrics.gapTight
        name.isEditable = false   // the row may have been renamed in place before
        name.textColor = dimmed ? .secondaryLabelColor : .labelColor
        icon.image = image
        icon.alphaValue = dimmed && !locked ? 0.5 : 1
        let isDot = mark?.0 == Self.changesDot
        // The dot stands where the letter would, in the letter's column. The letter says its word to VoiceOver.
        badge.letter = isDot ? "" : mark?.0 ?? ""
        dot.isHidden = !isDot
        lock.isHidden = !locked
        dot.color = mark?.1 ?? .secondaryLabelColor
        if isDot { badge.setAccessibilityLabel(String(localized: "Has changes")) }
    }
}

/// Shows the file at `path`, to read and not to change, inside a page that says itself what the file is: as a tab shows
/// it, without the bar of folders over it and without taking the keys. It returns once there is something to show.
package typealias FileView = @MainActor (_ path: String) async -> TabContent
