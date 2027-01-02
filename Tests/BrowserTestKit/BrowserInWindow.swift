import AppKit
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

extension PlaceTabs.Split {
    /// Two tabs side by side.
    init(left: String, right: String, share: Double = 0.5) {
        self.init([left, right], as: .columns)
        (columns[0].part, columns[1].part) = (share, 1 - share)
    }
}

/// The browser as it stands in the main window.
@MainActor extension Workbench {
    /// Shows a page alone, with the panel of its tabs, in a window with the room for both: it comes as another test
    /// left it, smaller or with its panels put away.
    @discardableResult func openBrowser(width: CGFloat = 1440) throws -> BrowserPlace {
        mainWindow?.setContentSize(NSSize(width: width, height: 900))
        shell?.right.item.isCollapsed = false   // open at once: the slide that opens it takes its time
        see(.web)
        showPanel(BrowserPlace.panel)
        shell?.inspector.showSelected()   // now: it hears of the choice a turn later
        mainWindow?.contentView?.layoutSubtreeIfNeeded()
        return try #require(place as? BrowserPlace)
    }
}

extension BrowserPlace {
    /// Leaves a page alone in the window with the key, or puts back all that was there.
    @MainActor func toggleZoom(_ tab: BrowserTab) {
        if !room.isZoomed, let id = id(of: tab) { come(id) }
        run("view.maximizePane")
    }
}
