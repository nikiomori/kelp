// The row of a screen that belongs to no project (`TabProvider.ownScreen`), over the projects: Agents Overview.
import AppKit
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

extension SidebarCell {
    /// Lays out the row: the screen's icon, which turns into ✕ under the pointer, its name, and how
    /// much there needs the user.
    func layoutScreen(_ uri: String) {
        icon.image = app.extensions.ownScreen(uri)?.icon
        icon.symbolConfiguration = .chrome()
        icon.contentTintColor = ink(.dim)
        fillSlot(icon)
        action.image = .symbol("xmark", String(localized: "Close"))
        action.toolTip = String(localized: "Close")
        layout(row: [slot, title, trailing])
    }

    /// The name says how the chat that Agents Overview talks through is doing, as a chat's own row would.
    func showScreen(_ uri: String) {
        title.stringValue = app.extensions.ownScreen(uri)?.title ?? ""
        let chat = uri == TabURI.overview ? app.workbench.overviewChat : nil
        showFolded([chat].compactMap { $0 })
        let count = uri == TabURI.overview ? OverviewNeed.all(app).count : 0
        trailing.stringValue = count > 0 ? CountCapsule.text(count) : ""
        trailing.textColor = .textOrange
        say(
            [title.stringValue] + (chat.map { [$0.statusWords] } ?? [])
                + (count > 0 ? [String(localized: "\(count) need you")] : []))
    }
}
