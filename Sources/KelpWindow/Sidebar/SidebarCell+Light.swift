// A row while the pointer rests on a chat (`Workbench.pointed`): the chat's row, files and pages keep their ink, and the
// rest go grey, as the tabs that aren't the chat's are.
import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import WorkbenchKit

extension SidebarCell {
    /// Whether the row goes grey while the pointer rests on a chat: another chat's row, or a file or page that isn't
    /// one of that chat's tabs. Projects, groups and the rows that fold keep their ink.
    var outsideLight: Bool {
        guard let chat = app.workbench.pointed else { return false }
        let tabs = ChatTabs(app: app)
        switch node.kind {
        case .agent(let id): return tabs.chat(of: id) != chat
        case .file(let screen, let uri):
            let layout = app.workbench.layouts[screen]
            let tab = layout.tab(uri: uri) ?? layout.fileTab(sameFileAs: uri, real: EditorArea.realPath)
            return !(tab.map { tabs.belongs($0, to: chat) } ?? false)
        case .page(let screen, let id):
            let tab = app.workbench.layouts[screen].allTabs.first { $0.id == id }
            let driven = ChatTabs.drivers(in: screen, app)
            return !(tab.map { tabs.belongs($0, to: chat, driven: driven) } ?? false)
        default: return false
        }
    }

    /// Greys the row, or brings its ink back, in a fade, as the pointer comes to rest on a chat or leaves it.
    func showLight() {
        let out = outsideLight
        guard out != outOfLight else { return }
        outOfLight = out
        title.crossfade()
        showRaised()
        showUnderline()
    }
}
