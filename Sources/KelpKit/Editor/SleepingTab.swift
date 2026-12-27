// A web page's tab that sleeps while nobody looks at it: its memory goes back, and it opens as it was when shown.
import Foundation

/// A tab that can be let go of while hidden and built again as it was.
@MainActor
package protocol SleepingTab: TabContent {
    /// Whether letting go of it could lose something, so a workspace that holds it stays loaded.
    var staysAwake: Bool { get }
    /// What builds the tab again as it is now.
    func waking() -> @MainActor () -> TabContent
    /// What the page weighs, while it is on screen ("210 MB").
    var weight: String? { get }
    /// Its chat closed, and the page closes with it: no question can keep it.
    func goesWithItsChat()
}

extension Workbench {
    /// Lets go of a hidden tab until it shows again. Its row and its tab keep its name.
    package func sleep(_ tab: SleepingTab) { window?.editors.area(holding: tab)?.sleep(tab) }
}

extension EditorArea {
    func sleep(_ tab: SleepingTab) {
        guard let id = contents.first(where: { $0.value === tab })?.key else { return }
        app.workbench.asleep[id] = tab.waking()
        app.workbench.pageLooks[id]?.fellAsleep()
        contents[id] = nil
        // The tab chosen in a workspace off screen: its pane lets go of it too, and builds it as the workspace shows.
        for group in groupViews.values where group.shown === tab.view {
            group.show(nil)
            unshown.insert(group.groupId)
        }
    }

    /// Whether the workspace stays loaded however long ago it showed: it holds unsaved files, or a page that plays,
    /// downloads, holds typed text or has an agent in it.
    var mustStay: Bool {
        !editedFiles.isEmpty || contents.values.contains { ($0 as? SleepingTab)?.staysAwake == true }
    }

    /// Puts the area's pages to sleep as the area itself is let go of.
    func sleepAll() { contents.values.compactMap { $0 as? SleepingTab }.forEach(sleep) }
}
