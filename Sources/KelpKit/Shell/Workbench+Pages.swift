// What a web page's row in the sidebar does to its tab.
import Foundation

extension Workbench {
    /// Closes a web page's tab from its row, the same way. It goes by the tab's id, because two tabs can show one page.
    @_spi(Window) public func closePage(_ tab: String, workspace: String) {
        (window?.editors.area(workspace) ?? area(workspace))?.closeTab(tab)
    }

    /// Brings a web page's tab to the front (a click on its row), with the keys in the page. While web pages are in
    /// sight without the chats it has the window to itself, unless only its pane can show it.
    @_spi(Window) public func showPage(_ tab: String, workspace: String) {
        let isWhole = hasPageBeside(workspace)
        if sight == .both { webHasKeys = false }   // its group's chat won't take the keys back from it a turn later
        area(workspace, comes: !isWhole)?.select(tab)
        if isWhole, sight != .both { see(chatPage?.tab == tab ? .web : .chats) }
    }

    /// Whether a page stands in no pane, only small over its chat or in the pages' half.
    package func isSmall(_ tab: String, in workspace: String) -> Bool { layouts[workspace].isSmall(tab) }

    /// Opens a page that stands small over its chat beside that chat, with the keys in it.
    package func showSmallPage(_ tab: String, workspace: String) { editors?.area(workspace)?.select(tab) }

    /// Mutes or unmutes a web page from its row.
    @_spi(Window) public func toggleSound(page tab: String, workspace: String) {
        window?.editors.area(workspace)?.toggleSound(tab)
    }

    /// Takes the speaker off a page that was let go of, as its sound went with it.
    func silence(page id: String) { if pageLooks[id]?.sound != nil { pageLooks[id]?.sound = nil } }
}

extension EditorArea {
    func toggleSound(_ tab: String) { (contents[tab] as? SoundingTab)?.toggleSound() }
}
