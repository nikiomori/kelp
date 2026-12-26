// A folder's row in the browser's list of tabs.
import AppKit
import DesignKit
import KelpKit

/// A folder's name over its tabs. A click folds it, and it is renamed where it stands. A live one with nothing in it
/// says why.
@MainActor
final class GroupName: PlaceRow {
    private let icon = NSImageView(), label = NSTextField(labelWithString: "")
    private let why = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        layer?.cornerRadius = Metrics.radiusMD
        label.lineBreakMode = .byTruncatingTail
        for part in [icon, label, why] as [NSView] { addSubview(part) }
        setAccessibilityRole(.disclosureTriangle)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ group: PlaceTabs.Group, tint: NSColor, note: LiveFolders.Note?, ending: BrowserPlace.Ending) {
        self.ending = ending
        close.toolTip =
            ending == .sleep ? String(localized: "Put Its Tabs to Sleep") : String(localized: "Close Folder")
        let kind = group.live == nil ? "" : ".badge.gearshape"
        icon.image = .symbol((group.folded ? "folder.fill" : "folder") + kind)
        icon.contentTintColor = tint
        if naming == nil { label.stringValue = group.name }
        label.font = .ui(TextSize.row, weight: .medium)
        why.stringValue = note?.words ?? ""
        why.font = .ui(TextSize.row)
        why.textColor = .secondaryLabelColor
        toolTip =
            note?.why
            ?? (group.folded ? String(localized: "Show the folder’s tabs") : String(localized: "Fold the folder"))
        setAccessibilityLabel([group.name, note?.words].compactMap { $0 }.joined(separator: ", "))
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let slot = Metrics.iconSlot, inset = Metrics.gapWide, high = label.intrinsicContentSize.height
        let words = ceil(why.fittingSize.width), start = inset + slot + Metrics.gapWide
        icon.frame = NSRect(x: inset, y: (bounds.height - slot) / 2, width: slot, height: slot)
        let button = layClose()
        let y = (bounds.height - high) / 2, end = min(button, bounds.width - inset) - words
        why.frame = NSRect(x: end, y: y, width: words, height: high)
        label.frame = NSRect(x: start, y: y, width: max(end - start - Metrics.gapTight, 0), height: high)
    }

    /// Types over its name where it stands. It always has one.
    func rename(_ done: @escaping (String?) -> Void) { edit(label) { done($0?.isEmpty == true ? nil : $0) } }
}
