// What a web page's row in the sidebar does to its tab.
import Foundation

extension Workbench {
    /// Closes a web page's tab from its row, the same way. It goes by the tab's id, because two tabs can show one page.
    func closePage(_ tab: String, workspace: String) {
        (window?.editors.area(workspace) ?? area(workspace))?.closeTab(tab)
    }

    /// Brings a web page's tab to the front (a click on its row), with the keys in the page.
    func showPage(_ tab: String, workspace: String) {
        showChats(of: workspace)
        area(workspace)?.select(tab)
    }

    /// Mutes or unmutes a web page from its row.
    func toggleSound(page tab: String, workspace: String) {
        window?.editors.area(workspace)?.toggleSound(tab)
    }

    /// Takes the speaker off a page that was let go of, as its sound went with it.
    func silence(page id: String) { if pageLooks[id]?.sound != nil { pageLooks[id]?.sound = nil } }
}

extension EditorArea {
    func toggleSound(_ tab: String) { (contents[tab] as? SoundingTab)?.toggleSound() }
}
