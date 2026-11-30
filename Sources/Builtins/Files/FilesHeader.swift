import AppKit
import DesignKit
import KelpKit

/// Builds the bar over the tree, which every inspector panel has: the search field, New File, and the other actions
/// in ⋯.
extension FilesPanel {
    func header() -> NSView {
        let plus = IconButton(
            .symbol("plus"), tip: String(localized: "New File"), target: self, action: #selector(newFile))
        let more = IconButton(
            .symbol("ellipsis.circle"), tip: String(localized: "More Actions"), target: self,
            action: #selector(showMore(_:)))
        showSearchOptions()
        return Bar.panel([search], [caseToggle, wordToggle, regexToggle, plus, more], stretching: search)
    }

    @objc private func showMore(_ sender: NSButton) {
        let menu = NSMenu()
        menu.add(String(localized: "New Folder…")) { [weak self] in self?.newFolder() }
        menu.add(String(localized: "New from Template…")) { [weak self] in self?.newFromTemplate() }
        menu.addItem(.separator())
        menu.add(String(localized: "Collapse All")) { [weak self] in self?.collapseAll() }
        sender.popUpMenuBelow(menu)
    }

    @objc func collapseAll() { outline.collapseItem(nil, collapseChildren: true) }
}
