// The tabs of the chat in the light (`ChatTabs`), in every pane of the area, and the pointer on a tab moving the light.
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension EditorArea {
    /// Lights the tabs of the chat in the light as the chat, the pointer and the tabs change.
    func followLight() {
        track(owner: self) { [weak self] in
            self?.chatTabs() ?? []
        } changed: { [weak self] lit in
            self?.litTabs = lit
            self?.groupViews.values.forEach { $0.strip.lit = lit }
        }
        track(owner: self) { [weak self] in
            self?.app.workbench.pointed != nil
        } changed: { [weak self] pointing in
            self?.groupViews.values.forEach { $0.strip.pointing = pointing }
        }
    }

    /// The ids of the tabs here of the chat in the light (`Workbench.litChat`).
    func chatTabs() -> Set<String> {
        app.workbench.litChat(in: workspaceId).map { ChatTabs(app: app).tabs(of: $0, in: workspaceId) } ?? []
    }

    /// The pointer came to tab `id`, or left the tabs: the light moves to the chat the tab stands for, if any.
    func pointed(tab id: String?) {
        let tab = id.flatMap { id in layout.allTabs.first { $0.id == id } }
        let driven = ChatTabs.drivers(in: workspaceId, app)
        app.workbench.point(at: tab.flatMap { ChatTabs(app: app).chat(pointedBy: $0, driven: driven) })
    }

    /// The tooltip of a tab a chat opened says which, after what it said already. VoiceOver reads it as the tab's help.
    func openedBy(_ item: TabStrip.Item, _ tab: TabRef) -> TabStrip.Item {
        guard item.card == nil, let chat = ChatTabs(app: app).openers(tab).last.flatMap(app.session) else {
            return item
        }
        var item = item
        let line = String(localized: "Opened by \(chat.displayTitle)")
        item.toolTip = [item.toolTip, line].compactMap { $0 }.joined(separator: "\n")
        return item
    }
}
