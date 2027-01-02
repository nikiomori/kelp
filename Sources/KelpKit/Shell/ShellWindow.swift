import AppKit
import Core
import WorkbenchKit

/// The main window as the shell and its tabs see it. What it is made of (the sidebar, the inspector, the columns)
/// stands in a module above this one, `KelpWindow`, so an edit there compiles no feature again.
@MainActor
package protocol ShellWindow: AnyObject {
    var window: NSWindow? { get }
    /// The editor areas, one per recent workspace.
    var editors: EditorHost { get }
    /// The chats, and a web page beside them.
    var halves: Halves { get }
    /// The user's agent at the edge of a page that is alone in the window.
    var agentTab: AgentTab { get }
    /// Whether the keys are in the pages' half.
    var webHoldsKeys: Bool { get }

    func showWorkspace(_ id: String?)
    /// Shows a page over the whole editor area. False when no extension makes it.
    func showPage(_ uri: String) -> Bool
    func show(_ sight: Sight)
    /// Shows the halves as they were left.
    func restoreHalves()
    /// Gives everything its place again: the pages in sight, or a panel, are others now.
    func followWall()
    /// Brings the chats' list in sight for a name to be typed in it.
    func bringList()

    func showInspector(panel: String, keys: Bool)
    /// A panel's controller, if it was shown before.
    func builtPanel(_ id: String) -> NSViewController?
    /// The user chose a panel: one that has no room beside the page comes over it.
    func panelChosen()
    /// Puts away a panel that lies over the page. False when none does.
    func putPanelAway() -> Bool

    /// Where a chat stands at the window's side, or the place for one with no row in sight.
    func sidePlace(of chat: String) -> NSRect
    /// The card that says in full what a tab holds. `underTabs`: it leaves out the place.
    func card(underTabs: Bool) -> any RowCard
}

/// The card by a row or a tab that says in full what it holds, once the pointer has rested there.
@MainActor
@_spi(Window) public protocol RowCard: AnyObject {
    /// The pointer is over a row, or over nothing.
    func hover(_ kind: SidebarItem.Kind?, rect: NSRect, in view: NSView)
    func close()
}
