// The row of a screen that belongs to no project (`TabProvider.ownScreen`), over the projects: Agents Overview.
import AppKit
import DesignKit

extension SidebarCell {
    /// Lays out the row: the screen's icon, which turns into ✕ under the pointer, and its name.
    func layoutScreen(_ uri: String) {
        icon.image = app.extensions.ownScreen(uri)?.icon
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = ink(.dim)
        fillSlot(icon)
        action.image = .symbol("xmark", String(localized: "Close"))
        action.toolTip = String(localized: "Close")
        layout(row: [slot, title])
    }

    func showScreen(_ uri: String) {
        title.stringValue = app.extensions.ownScreen(uri)?.title ?? ""
        paint(ink(.full))
        say([title.stringValue])
    }
}
