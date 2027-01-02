// The window as the shell sees it (`ShellWindow`), and the way back for the window's own commands.
import AppKit
import Core
@_spi(Window) import KelpKit

extension MainWindowController: ShellWindow {
    func followWall() { followWall(after: []) }
    func builtPanel(_ id: String) -> NSViewController? { inspector.built(id) }
    func putPanelAway() -> Bool {
        guard panelOver.isUp else { return false }
        endPeek()
        return true
    }
    func sidePlace(of chat: String) -> NSRect { sideRow(of: chat) ?? sideEdge }
    func card(underTabs: Bool) -> any RowCard { HoverCard(app: app, underTabs: underTabs) }
}

extension Workbench {
    /// The main window with all it is made of.
    var shell: MainWindowController? { window as? MainWindowController }
}
