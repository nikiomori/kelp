// The tabs of a chat: its own tab and the tabs it opened. They are in full ink while the chat has the focus, and the
// light moves to another chat's tabs while the pointer rests on that chat, its row or one of its tabs.
import Core
import DesignKit
import Foundation
import WorkbenchKit

@MainActor
@_spi(Window) public struct ChatTabs {
    package let app: AppModel
    package init(app: AppModel) { self.app = app }

    /// The chat a session counts with: itself, or for a helper an agent started, the chat that started it (whose row it
    /// shares).
    package func chat(of id: String) -> String {
        var id = id, seen: Set<String> = []
        while seen.insert(id).inserted, let parent = app.session(id)?.parent { id = parent }
        return id
    }

    /// The chats that opened a tab, the latest last: the session that started a command's tab, the chat an agent's
    /// page belongs to, the chat driving a page with the user's login (`driven`, by tab id), and those Kelp recorded
    /// (`TabRef.by`).
    func openers(_ tab: TabRef, driven: [String: String] = [:]) -> [String] {
        var ids: [String] = []
        if TabURI.scheme(tab.uri) == "session", let origin = app.session(TabURI.body(tab.uri))?.origin {
            ids.append(origin)
        }
        ids += [TabURI.agentPageSession(tab.uri), driven[tab.id]].compactMap { $0 } + (tab.by ?? [])
        return ids.filter { app.session($0)?.isAgent == true }.map(chat(of:))
    }

    /// The chat a tab stands for under the pointer: the chat whose tab it is, or else the chat that opened it last.
    func chat(pointedBy tab: TabRef, driven: [String: String] = [:]) -> String? {
        if TabURI.scheme(tab.uri) == "session", case let id = TabURI.body(tab.uri), app.session(id)?.isAgent == true {
            return chat(of: id)
        }
        return openers(tab, driven: driven).last
    }

    /// Whether the tab is `chat`'s: its own (or a helper's) tab, or one it opened.
    package func belongs(_ tab: TabRef, to chat: String, driven: [String: String] = [:]) -> Bool {
        if TabURI.scheme(tab.uri) == "session", self.chat(of: TabURI.body(tab.uri)) == chat { return true }
        return openers(tab, driven: driven).contains(chat)
    }

    /// The ids of `chat`'s tabs in a workspace.
    func tabs(of chat: String, in workspace: String) -> Set<String> {
        let driven = Self.drivers(in: workspace, app)
        return Set(app.workbench.layouts[workspace].allTabs.filter { belongs($0, to: chat, driven: driven) }.map(\.id))
    }

    /// The chats driving pages in a workspace, by tab id (`TabProvider.driven`).
    package static func drivers(in workspace: String, _ app: AppModel) -> [String: String] {
        app.extensions.all.tabs.compactMap(\.driven).reduce(into: [:]) { all, driven in
            all.merge(driven(workspace).mapValues(\.session)) { first, _ in first }
        }
    }
}

@MainActor
extension Workbench {
    /// The pointer came to rest on `chat` (its tab, its row, or a tab it opened), or left (nil). The light moves to
    /// that chat's tabs once the pointer rests as long as a hover card waits (sooner right after another), so a pointer
    /// passing over makes nothing blink, and goes back to the chat in front when it leaves.
    @_spi(Window) public func point(at chat: String?) {
        guard let chat else {
            guard pointed != nil else { return pointing.cancel() }
            pointing.after(Motion.hoverClose) { [weak self] in
                self?.pointed = nil
                self?.pointedLeft = Date()
            }
            return
        }
        guard pointed != chat else { return pointing.cancel() }
        let warm = pointed != nil || pointedLeft.map { -$0.timeIntervalSinceNow < Motion.hoverWarm } == true
        pointing.after(warm ? Motion.hoverOpenWarm : Motion.hoverOpen) { [weak self] in self?.pointed = chat }
    }

    /// The chat whose tabs are lit in a workspace: the one the pointer rests on, else, in the workspace on screen, the
    /// chat in front.
    func litChat(in workspace: String) -> String? {
        pointed ?? (workspace == workspaceId ? agentInFront.map { ChatTabs(app: app).chat(of: $0.id) } : nil)
    }

    /// Records that `session` opened the tab showing `uri` in a workspace, or brought it forward (`kelp open`).
    func noteOpened(_ uri: String, by session: String?, in workspace: String?) {
        guard let session, let wid = workspace ?? workspaceId else { return }
        let layout = layouts[wid]
        let tab =
            layout.pageTab(for: uri) ?? layout.tab(uri: uri)
            ?? layout.fileTab(sameFileAs: uri, real: EditorArea.realPath)
        if let tab { note(tab: tab.id, openedBy: session, in: wid) }
    }

    /// Records that `session` opened tab `id` in a workspace (`TabRef.by`).
    package func note(tab id: String, openedBy session: String, in workspace: String) {
        var layout = layouts[workspace]
        guard let gid = layout.group(of: id), let index = layout.groups[gid]?.tabs.firstIndex(where: { $0.id == id })
        else { return }
        layout.groups[gid]?.tabs[index].opened(by: session)
        guard let area = editors?.area(workspace) else { return layouts[workspace] = layout }
        area.layout = layout
        area.refreshGroup(gid)   // its tooltip says which chat opened it
    }
}
