import Foundation

public struct TabRef: Codable, Hashable, Sendable {
    public var id = UUID().uuidString
    public var uri: String
    /// The sessions that asked Kelp to open this tab or bring it forward (`kelp open`, a page with the user's login,
    /// Follow Edits), latest last. It is kept with the layout, so it outlasts a restart; nil for a tab only the user
    /// opened.
    public var by: [String]?

    /// Records that `session` opened the tab, as the latest of its openers.
    public mutating func opened(by session: String) {
        by = (by ?? []).filter { $0 != session } + [session]
    }
}

public struct GroupModel: Codable, Equatable {
    public var id = UUID().uuidString
    public var tabs: [TabRef] = []
    public var selected: String?
    public var selectedTab: TabRef? { tabs.first { $0.id == selected } ?? tabs.first }
}

/// One workspace's editor area: groups of tabs arranged by a split tree (LayoutNode panes are group ids).
/// Persisted per workspace (by the app) so a relaunch shows the same arrangement.
public struct WorkspaceLayout: Codable, Equatable {
    public var root: LayoutNode?
    public var groups: [String: GroupModel] = [:]
    public var focused: String?
    /// The tabs that were in front before another one was, the latest last: closing a tab goes back to where you were.
    public private(set) var seen: [String]?
    /// Divider positions the user dragged: each split's shares, keyed by its children's first group ids.
    public var sizes: [String: [Double]]?
    /// Whether the panes are the user's (split or dragged by hand, or agents switched to tabs), in which case agents
    /// aren't put side by side.
    public var manual: Bool?
    /// Whether every pane shows beside a web page too, as the user asked for there. Panes that Kelp put side by side
    /// are one there otherwise (`fold`).
    public var allBesidePage: Bool?
    /// The chat's tab whose pane the files share, where one more pane would leave the chats too little room (`tile`).
    public var over: String?
    /// The panes as they were before they became one.
    public var folded: Panes?
    /// The pages agents work in, each with its chat (`TabRef.by`). They stand in no pane: a small picture over the chat
    /// shows them, until the user opens one.
    public var small: [TabRef]?

    public init() {}

    /// Every tab, in reading order, then the pages that stand small.
    public var allTabs: [TabRef] { paneTabs + (small ?? []) }
    public var paneTabs: [TabRef] { (root?.sessions ?? []).compactMap { groups[$0] }.flatMap(\.tabs) }
    public func isSmall(_ tab: String) -> Bool { small?.contains { $0.id == tab } == true }
    public var focusedGroup: GroupModel? {
        focused.flatMap { groups[$0] } ?? root?.sessions.first.flatMap { groups[$0] }
    }
    /// Returns the tabs being looked at, not merely on screen: with several panes, the focused pane's selected tab, or
    /// else the single pane's.
    public func attendedTabs(zoomed: String?) -> [TabRef] {
        let panes = zoomed.map { [$0] } ?? root?.sessions ?? []
        return (panes.count > 1 ? [focusedGroup?.id].compactMap { $0 } : panes).compactMap { groups[$0]?.selectedTab }
    }
    /// The tabs on screen in the panes besides the focused one.
    public var shownBeside: [TabRef] {
        let panes = root?.sessions ?? [], focused = focusedGroup?.id
        return panes.count > 1 ? panes.filter { $0 != focused }.compactMap { groups[$0]?.selectedTab } : []
    }
    public func group(of tab: String) -> String? { groups.first { $0.value.tabs.contains { $0.id == tab } }?.key }
    public func tab(uri: String) -> TabRef? { allTabs.first { $0.uri == uri } }

    /// Puts `new` in the tab that showed `old`, in its place (a restarted session, a file saved under a new name).
    /// Returns nil when no tab shows `old`. A tab that already shows `new` is removed, because there is one tab per
    /// URI, and the daemon's event for a restarted session can come before the restart's answer.
    @discardableResult
    public mutating func replace(_ old: String, with new: String) -> TabRef? {
        guard let ref = tab(uri: old) else { return nil }
        if let dup = tab(uri: new) { remove(dup.id) }
        guard let gid = group(of: ref.id), let position = groups[gid]?.tabs.firstIndex(of: ref) else { return nil }
        groups[gid]?.tabs[position].uri = new
        if TabURI.scheme(old) == "session", TabURI.scheme(new) == "session" {   // its pages stay with the chat
            let (was, now) = (TabURI.body(old), TabURI.body(new))
            small = small?.map { page in
                var page = page
                if page.by?.contains(was) == true { page.opened(by: now) }
                return page
            }
        }
        return ref
    }

    /// Adds a tab to `group` (or the focused group, or a new one) and selects it; with `select` false it waits behind
    /// what's shown (nothing moves for a session someone else started).
    @discardableResult
    public mutating func add(_ uri: String, to group: String? = nil, at index: Int? = nil, select: Bool = true)
        -> TabRef
    {
        let ref = TabRef(uri: uri)
        if select { leaveFront() }
        let gid = group ?? focusedGroup?.id ?? newGroup(beside: nil, vertical: true)
        guard var model = groups[gid] else { return ref }
        model.tabs.insert(ref, at: min(index ?? model.tabs.count, model.tabs.count))
        if select || model.selected == nil { model.selected = ref.id }
        groups[gid] = model
        if select { focused = gid }
        return ref
    }

    /// Puts a tab of another layout at the end of the focused group, as it is, behind what's shown.
    public mutating func take(_ tab: TabRef) {
        let gid = focusedGroup?.id ?? newGroup(beside: nil, vertical: true)
        groups[gid]?.tabs.append(tab)
        if groups[gid]?.selected == nil { groups[gid]?.selected = tab.id }
    }

    /// Adds a page that `chat` opened to work in.
    public mutating func addSmall(_ uri: String, by chat: String) -> TabRef {
        var page = TabRef(uri: uri)
        page.opened(by: chat)
        keepSmall(page)
        return page
    }

    /// Keeps a page small, as it is.
    public mutating func keepSmall(_ page: TabRef) { small = (small ?? []).filter { $0.id != page.id } + [page] }

    /// The pages `chat` works in: those that stand small, and one the user took into a pane.
    public func pages(of chat: String) -> [TabRef] {
        smallPages(of: chat) + paneTabs.filter { TabURI.agentPageSession($0.uri) == chat }
    }
    public func smallPages(of chat: String) -> [TabRef] { small?.filter { $0.by?.last == chat } ?? [] }

    /// Follows a page to another address.
    public mutating func follow(_ tab: String, to uri: String) {
        if let index = small?.firstIndex(where: { $0.id == tab }) {
            small?[index].uri = uri
        } else if let gid = group(of: tab), let index = groups[gid]?.tabs.firstIndex(where: { $0.id == tab }) {
            groups[gid]?.tabs[index].uri = uri
        }
    }

    /// A new empty group next to `beside` (the right / below), or the first one.
    @discardableResult
    public mutating func newGroup(beside: String?, vertical: Bool, before: Bool = false) -> String {
        leaveFront()
        let model = GroupModel()
        groups[model.id] = model
        if let beside, let tree = root {
            root = tree.inserting(model.id, beside: beside, vertical: vertical, before: before)
        } else if let tree = root {
            root = tree.inserting(model.id, beside: tree.sessions.last ?? model.id, vertical: vertical, before: false)
        } else {
            root = .pane(model.id)
        }
        focused = model.id
        return model.id
    }

    /// Brings a tab in front. One that is there already isn't left (`leaveFront`): a tab just added is selected again.
    public mutating func select(_ tab: String) {
        if focusedGroup?.selectedTab?.id != tab { leaveFront() }
        bringForward(tab)
    }
    mutating func bringForward(_ tab: String) {
        guard let gid = group(of: tab) else { return }
        groups[gid]?.selected = tab
        focused = gid
    }

    /// Goes to a pane, with the tab it shows.
    public mutating func focus(pane: String) {
        if focusedGroup?.id != pane { leaveFront() }
        focused = pane
    }

    /// Notes the tab in front as one you were in, before another one is.
    private mutating func leaveFront() {
        guard let front = focusedGroup?.selectedTab?.id, seen?.last != front else { return }
        seen = (seen ?? []).filter { $0 != front } + [front]
    }

    /// Removes a tab; an emptied group disappears unless it's the last one. The tab beside it takes its place, and a
    /// file or a page has the keys there: several are closed one after another. A chat or a terminal sends what is
    /// typed, so before one of these the keys go back to where they were.
    public mutating func remove(_ tab: String) {
        if isSmall(tab) {
            small?.removeAll { $0.id == tab }
            if small?.isEmpty == true { small = nil }
            return
        }
        guard let gid = group(of: tab), var model = groups[gid],
            let position = model.tabs.firstIndex(where: { $0.id == tab })
        else {
            return
        }
        let shown = model.selectedTab?.id == tab, wasFront = shown && focusedGroup?.id == gid
        model.tabs.remove(at: position)
        seen?.removeAll { $0 == tab }
        let beside = model.tabs.isEmpty ? nil : model.tabs[min(position, model.tabs.count - 1)]
        let isRead = beside.map { TabURI.scheme($0.uri) != "session" } ?? false
        if shown {
            let before = isRead ? nil : seen?.last { id in model.tabs.contains { $0.id == id } }
            model.selected = before ?? beside?.id
        }
        groups[gid] = model
        let heir = model.tabs.isEmpty ? root?.pane(inPlaceOf: gid) : nil
        if heir != nil { (groups[gid], root) = (nil, root?.removing(gid)) }
        if wasFront, !isRead { focused = seen?.compactMap { group(of: $0) }.last ?? heir ?? gid }
    }

    /// Moves a tab into another group (index nil = end), or into a new group split off `target` (edge).
    /// `index` is a gap between the target's tabs as they are now, the moved tab included (where the drop bar shows).
    public mutating func move(_ tab: String, to target: String, index: Int? = nil) {
        guard let from = group(of: tab), let ref = groups[from]?.tabs.first(where: { $0.id == tab }) else { return }
        leaveFront()
        if from == target, var model = groups[from], let position = model.tabs.firstIndex(of: ref) {
            model.tabs.remove(at: position)
            // the gaps after it moved left by one
            let at = index.map { $0 > position ? $0 - 1 : $0 } ?? model.tabs.count
            model.tabs.insert(ref, at: min(at, model.tabs.count))
            model.selected = ref.id
            groups[from] = model
            focused = from
            return
        }
        guard groups[target] != nil else { return }   // a stale drop target: the tab stays where it was
        remove(tab)
        guard var model = groups[target] else { return }
        model.tabs.insert(ref, at: min(index ?? model.tabs.count, model.tabs.count))
        model.selected = ref.id
        groups[target] = model
        focused = target
    }

    /// Moves the tab into a new group along a whole side of the editor area (dropped at its outer edge), at full height
    /// or width.
    public mutating func splitRoot(_ tab: String, vertical: Bool, before: Bool) {
        guard let ref = allTabs.first(where: { $0.id == tab }), let tree = root,
            tree.sessions.count > 1 || groups[tree.sessions[0]]?.tabs.count ?? 0 > 1
        else { return }
        remove(tab)
        leaveFront()
        let model = GroupModel()
        groups[model.id] = model
        groups[model.id]?.tabs = [ref]
        groups[model.id]?.selected = ref.id
        let kids: [LayoutNode]
        if case .split(let splitVertical, let children) = root ?? tree, splitVertical == vertical {
            kids = before ? [.pane(model.id)] + children : children + [.pane(model.id)]
        } else {
            kids = before ? [.pane(model.id), root ?? tree] : [root ?? tree, .pane(model.id)]
        }
        root = .split(vertical: vertical, children: kids)
        focused = model.id
    }

    public mutating func split(_ tab: String, from target: String, vertical: Bool, before: Bool) {
        guard let ref = allTabs.first(where: { $0.id == tab }) else { return }
        let alone = group(of: tab) == target && groups[target]?.tabs.count == 1
        guard !alone else { return }   // splitting a group off itself with its only tab changes nothing
        remove(tab)
        let gid = newGroup(beside: groups[target] == nil ? nil : target, vertical: vertical, before: before)
        groups[gid]?.tabs = [ref]
        groups[gid]?.selected = ref.id
    }
}
