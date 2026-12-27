// Closing in the browser goes in two steps for what is kept: a pinned tab or a folder first lets go of its pages, and
// once they are gone it can be closed itself. A loose tab closes at once.
import AppKit
import DesignKit
import KelpKit

extension BrowserPlace {
    /// What closing does to a tab or a folder now.
    enum Ending { case sleep, close }

    /// nil when closing does nothing: a tile, or a live folder's pull request, whose page isn't open.
    func ending(_ id: String) -> Ending? {
        guard let page = tabs[id], page.stays else { return .close }
        if isAwake(id) { return .sleep }
        return page.tile || isPull(page) ? nil : .close
    }
    /// A pull request is in its live folder as long as it's open: it can't be closed there.
    func isPull(_ page: PlaceTabs.Page) -> Bool {
        page.project != nil && tabs.group(page.group)?.live?.feed == nil
    }
    func ending(folder id: String) -> Ending { inside(id).contains(where: isAwake) ? .sleep : .close }
    /// Whether a tab's page is open, or sleeps by itself as it was left, or its folded folder shows it, and so for the
    /// tab beside it.
    private func isAwake(_ id: String) -> Bool {
        tabs.unit(id).contains {
            live[$0] != nil || asleep[$0] != nil || $0 == tabs.front || tabs[$0]?.out == true
        }
    }
    private func inside(_ folder: String) -> [String] { tabs.pages.filter { $0.group == folder }.map(\.id) }

    /// ⌘W, a middle click and the button on the row. Of several picked tabs, the kept ones that sleep already are left
    /// alone while there is anything else to close or to put to sleep, but not when it's one of them that is closed.
    func finish(_ id: String) {
        let ids = whole(together(id)), awake = ids.filter { ending($0) == .sleep }
        let gone = ids.filter { ending($0) == .close }, loose = gone.filter { tabs[$0]?.stays != true }
        let all = gone.contains(id) && !loose.contains(id) || loose.isEmpty && awake.isEmpty
        end(awake, close: all ? gone : loose)
    }
    /// Puts kept tabs to sleep, with those beside them, and closes others.
    func end(_ awake: [String], close gone: [String] = []) {
        let kept = Array(Set(awake.flatMap(tabs.unit)))
        Task {
            guard await letGo(kept + gone), let space = (kept + gone).first.flatMap(all.space(of:)) else { return }
            var tabs = all.spaces[space].tabs   // in one change: no tab that goes comes in front on the way
            let id = all.spaces[space].id, wasFront = gone.contains { $0 == tabs.front }
            let chat = wasFront && id == all.current ? chatBehind(gone) : nil
            // The page it stood in for gets the keys, or of those beside it the one used last.
            if wasFront, let front = tabs.front {
                let opener = tabs.opener(of: front), all = [tabs.waiting(for: front)].compactMap(\.self)
                if let next = (all + byUse(tabs.unit(front))).first(where: { !gone.contains($0) }) { tabs.front = next }
                tabs.close(gone)
                if opener != nil, tabs.front == opener { zoomed = nil }   // it's as alone as this one was
            } else {
                tabs.close(gone)
            }
            tabs.rest(kept)   // after, or the tab that opened one of the others would come in front
            let back = tabs.closed.map(\.id).filter(gone.contains)
            if let chat {   // first: a page that comes in front in sight would load
                goBack(to: chat)
                if tabs[chat.before] != nil { tabs.front = chat.before }
            }
            all.spaces[space].tabs = tabs   // a private space goes with its last tab
            if back.count > 1 {
                offer(back: String(localized: "Closed \(back.count) tabs."), in: id) {
                    $0.reopen(back, inFront: wasFront)
                }
            }
        }
    }
    /// The chat to go back to once `gone` closes: the page in front came from its link, is in sight, and leaves none
    /// beside it.
    private func chatBehind(_ gone: [String]) -> PlaceTabs.Chat? {
        guard app.workbench.inPlace, guest == nil, let front = tabs.front, tabs.waiting(for: front) == nil,
            tabs.unit(front).allSatisfy(gone.contains)
        else { return nil }
        return tabs[front]?.chat.flatMap { app.session($0.session) == nil ? nil : $0 }
    }
    /// The button on a folder's row. With its pages gone it folds.
    func finishFolder(_ id: String) {
        guard ending(folder: id) == .sleep else { return closeFolder(id) }
        let ids = inside(id)
        Task {
            guard await letGo(ids), let space = all.space(ofFolder: id) else { return }
            all.spaces[space].tabs.rest(ids)
            all.spaces[space].tabs.change(group: id) { $0.folded = true }
        }
    }
    /// Closes the pages of tabs that stay. False when one doesn't close.
    private func letGo(_ ids: [String]) async -> Bool {
        for id in ids {
            if let tab = live[id], await !tab.close() { return false }
            drop(id)
        }
        return true
    }
    /// Forgets a tab's page. A download may keep the page, but not what it plays.
    func drop(_ id: String) {
        if let tab = live[id] { keepState(of: tab, as: id) }   // for Reopen Closed Tab
        live[id]?.web.loadHTMLString("", baseURL: nil)
        (live[id], asleep[id]) = (nil, nil)
    }

    func close(_ tab: BrowserTab) {
        if let window = small(of: tab) { return close(window) }
        if tab === glance?.page { glance(goes: .close) } else { id(of: tab).map(close) }
    }
    func close(_ id: String) { close([id]) }
    func close(_ ids: [String]) { end([], close: ids) }
    /// Closes a folder with its tabs, which one click or ⌘⇧T brings back.
    func closeFolder(_ id: String) {
        guard let folder = tabs.group(id) else { return }
        let space = all.current, inside = inside(id)
        Task {
            for tab in inside.compactMap({ live[$0] }) where await !tab.close() { return }
            guard let at = all.space(ofFolder: id) else { return }
            all.spaces[at].tabs.close(folder: id)
            if !inside.isEmpty {
                offer(back: String(localized: "Closed the folder “\(folder.name)”."), in: space) { $0.reopen(id) }
            }
        }
    }
    /// Says what closed, with an Undo.
    private func offer(back words: String, in space: String, _ undo: @escaping (inout PlaceTabs) -> Void) {
        guard all.spaces.contains(where: { $0.id == space }) else { return }
        let undoes: @MainActor () -> Void = { [weak self] in
            guard let self, all.spaces.contains(where: { $0.id == space }) else { return }
            all.current = space
            var tabs = tabs
            undo(&tabs)
            self.tabs = tabs
        }
        Banner.show(words, action: (String(localized: "Undo"), undoes))
    }
}
