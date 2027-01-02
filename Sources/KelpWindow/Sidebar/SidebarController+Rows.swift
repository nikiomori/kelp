// The rows told that what they show changed.
import AppKit
@_spi(Window) import KelpKit

extension SidebarController {
    /// Updates the rows on the next turn of the run loop, once, however many of the things they show changed: a chat
    /// that came changed four of those followed here, and each updated every row.
    func updateRowsSoon() {
        guard !updatesRows else { return }
        updatesRows = true
        DispatchQueue.main.async { [weak self] in
            self?.updatesRows = false
            self?.updateVisibleCells()
        }
    }
    func updateVisibleCells() {
        updateCard()
        for row in 0..<outline.numberOfRows {
            (outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell)?.update()
        }
        updateHeaders()
    }
}
