// The note beside a page in the browser. It belongs to the page's tab, and comes and goes with it.
import AppKit
import DesignKit
import KelpKit
import WorkbenchKit

@MainActor
final class PlaceBeside {
    private unowned let place: BrowserPlace
    let box = NSView(), grip = SideGrip()
    private(set) var panel: NotePanel?
    /// Those of other tabs, as they were left.
    private var kept: [String: NotePanel] = [:]
    private var room = NSRect.zero
    /// How wide it is pulled to now. It is kept once the edge is let go.
    private var pulled: CGFloat?
    static let narrowest = Metrics.settingField, usual = Metrics.codeCardWidth

    init(_ place: BrowserPlace) {
        self.place = place
        grip.onDrag = { [weak self] at in
            guard let self else { return }
            pulled = max(room.maxX - at.x - Metrics.gapWide / 2, Self.narrowest)
            box.superview?.needsLayout = true
        }
        grip.onEnd = { [weak self] in
            guard let self, let pulled else { return }
            self.pulled = nil
            self.place.all.besideWidth = Double(pulled)
        }
        track(owner: self) { [weak self] in
            Values(self?.wanted, self?.panel?.content.uri)
        } changed: { [weak self] _ in
            self?.follow()
        }
    }

    /// The note of the tab in front, or of one it's shown side by side with.
    var wanted: String? {
        let tabs = place.tabs, pair = place.shownTab.map(tabs.unit) ?? []
        return pair.compactMap { tabs[$0]?.beside }.first { TabURI.scheme($0) == "file" }
    }

    func follow() {
        let uri = wanted, used = Set(place.all.pages.compactMap(\.beside))
        kept = kept.filter { used.contains($0.key) }
        guard uri != panel?.content.uri else { return }
        panel?.removeFromSuperview()
        panel = uri.flatMap { uri in
            kept[uri] ?? NotePanel(uri, app: place.app) { [weak self] in self?.place.closeBeside() }
        }
        if let uri, let panel {
            kept[uri] = panel
            box.pin(panel)
        }
        box.superview?.needsLayout = true   // not `place.half`: this runs while that is being made
    }

    var held: [TabContent] { kept.values.map(\.content) }

    /// Shares the room between the pages and the note, whose bars keep clear of the window's own buttons. A page alone
    /// in the window has all of it.
    func lay(in room: NSRect, clear: (start: CGFloat, end: CGFloat)) {
        self.room = room
        let panel = place.room.isZoomed ? nil : panel
        for part in [box, grip] as [NSView] { part.isHidden = panel == nil }
        place.pages.clear = (clear.start, panel == nil ? clear.end : 0)
        guard let panel else { return place.pane.frame = room }
        let gap = Metrics.gapWide, most = max(room.width - gap - Self.narrowest, room.width / 2)
        let width = min(pulled ?? place.all.besideWidth.map { CGFloat($0) } ?? Self.usual, most).rounded()
        let left = max(room.width - gap - width, 0)
        place.pane.frame = NSRect(x: room.minX, y: room.minY, width: left, height: room.height)
        box.frame = NSRect(x: room.minX + left + gap, y: room.minY, width: width, height: room.height)
        grip.frame = NSRect(x: room.minX + left, y: room.minY, width: gap, height: room.height)
        panel.end = max(clear.end - gap, 0)
    }

    /// Whether the user types there: what the keys do is for it then.
    var hasFocus: Bool { (box.window?.firstResponder as? NSView)?.isDescendant(of: box) == true }
}

/// A note under its bar: what it is about, and the ways to the chats' tabs and away.
@MainActor
final class NotePanel: NSView {
    let content: TabContent
    private let trail = NSView()
    private lazy var trailing = trail.widthAnchor.constraint(equalToConstant: 0)
    /// Room at the bar's end for the window's own buttons.
    var end: CGFloat = 0 {
        didSet {
            guard end != oldValue else { return }
            trailing.constant = end
            trail.isHidden = end == 0
        }
    }

    init?(_ uri: String, app: AppModel, onClose: @escaping () -> Void) {
        guard let content = app.workbench.content(of: uri) else { return nil }
        self.content = content
        super.init(frame: .zero)
        let icon = NSImageView(image: .symbol("note.text")), name = NSTextField(labelWithString: "")
        name.font = .ui(TextSize.body, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let go = IconButton(.symbol("arrow.up.forward.app"), tip: String(localized: "Show with the Agents")) {
            app.workbench.showChats()
            app.workbench.open(uri)
        }
        let close = IconButton(.symbol("xmark"), tip: String(localized: "Close (⌘W)")) { onClose() }
        trail.isHidden = true
        let card = app.workbench.placeCard()
        card.pin(content.view)
        pin(stacked(Bar.title([icon, name], [go, close, trail]), card))
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            icon.heightAnchor.constraint(equalToConstant: Metrics.iconSlot), trailing
        ])
        track(owner: self) { [content] in
            (content.title as NSString).deletingPathExtension
        } changed: { [weak name] in
            name?.stringValue = $0
        }
    }
    required init?(coder: NSCoder) { fatalError() }
}

extension BrowserPlace {
    /// Those shown with the one in front are each their own, and others shown together are one.
    var recent: [(id: String, name: String, site: String, icon: NSImage, at: Date)] {
        let front = tabs.front, here = front.map(tabs.unit) ?? []
        var known: Set<String> = []
        let others = byUse(tabs.pages.filter { $0.seen != nil && $0.id != front }.map(\.id))
        let own = ([front].compactMap(\.self) + others).filter {
            here.contains($0) || known.insert(tabs.unit($0)[0]).inserted
        }.compactMap { tabs[$0] }.map { page in
            let all = here.contains(page.id) ? [page] : tabs.unit(page.id).compactMap { tabs[$0] }
            let site = all.count > 1 ? nil : SiteIcons.site(page.address)
            let name = all.map(\.called).joined(separator: " + ")
            return (page.id, name, site ?? "", side.icon(page), lastUse(page.id))
        }
        // A chat's page is in front of them, and none of them itself.
        let page = guest.map { page in
            let site = SiteIcons.site(TabURI.pageURL(page.uri)) ?? ""
            return [(Self.chatPage, page.title, site, page.icon ?? NSImage(), lastUse(Self.chatPage))]
        }
        return Array(((page ?? []) + own).prefix(10))   // the one in front, and those the keys 1 to 9 pick
    }
    func show(_ tab: String) { if tabs[tab] != nil { bring(tab) } }

    /// The one in front comes first, then the pinned ones, then the few seen last: the rest is in the list.
    func sites(_ most: Int) -> [PageSite] {
        let all = tabs.leads { $0.address != PlaceTabs.blank }, loose = Set(all.filter { !$0.pinned }.map(\.id))
        let first = tabs.front.map { [tabs.unit($0)[0]] } ?? []
        let last = tabs.recent.map { tabs.unit($0.id)[0] }.filter(loose.contains).prefix(4)
        var picked: Set<String> = []
        for id in first + all.filter(\.pinned).map(\.id) + last where picked.count < most { picked.insert(id) }
        return all.filter { picked.contains($0.id) }.map { page in
            let name = tabs.unit(page.id).compactMap { tabs[$0]?.called }.joined(separator: " + ")
            return PageSite(
                id: page.id, name: name, icon: side.icon(page),
                isOn: app.workbench.inPlace && guest == nil && page.id == first.first)
        }
    }
    func menu(for tab: String) -> NSMenu? { side.menu(for: tab) }

    /// The chat in sight beside the pages.
    var chat: String? {
        app.workbench.focusedTab.flatMap { TabURI.scheme($0) == "session" ? TabURI.body($0) : nil }
    }

    /// Shows a note beside a tab, the one in front if none is named.
    func show(beside uri: String, on id: String? = nil) {
        guard let id = id ?? tabs.front else { return }
        tabs.set(beside: uri, on: id)
        beside.follow()
        if id == tabs.front { beside.panel?.content.focus() }
    }

    /// The note's file is kept.
    func closeBeside() {
        guard let content = beside.panel?.content else { return }
        Task {
            if let note = content as? SavableTab, await !note.close() { return }
            for space in all.spaces.indices {
                for page in all.spaces[space].tabs.pages where page.beside == content.uri {
                    all.spaces[space].tabs.set(beside: nil, on: page.id)
                }
            }
            beside.follow()
            focus()
        }
    }

    var held: [TabContent] { beside.held }

    /// Its page waits while the half is out of sight: a list of tabs alone loads none.
    func away(_ gone: Bool) {
        isAway = gone
        if gone { closeCommand() } else { showFront() }
        pages.inSight.forEach { $0.floatWatched(gone) }
    }

    /// An empty page beside the one in front, its address to be typed.
    func openBeside() {
        guard let front = tabs.front else { return }
        let id = tabs.open(PlaceTabs.blank, from: front, inFront: false)
        split(front, with: id)
        frontPage?.focusAddress()
    }

    /// Takes a pinned tab back to the page it was pinned at.
    func goHome(_ id: String) {
        guard let home = tabs[id]?.pinnedAt else { return }
        tabs.front = id
        go(home)
    }

    /// Puts one of the pages shown together back among the tabs, and the keys go to the one used last. An empty one
    /// just goes.
    func closeHalf(_ tab: BrowserTab) {
        guard let id = id(of: tab), let other = byUse(tabs.unit(id).filter { $0 != id }).first else { return }
        var tabs = tabs
        tabs.unsplit(id)
        if tabs.front == id { tabs.front = other }
        self.tabs = tabs
        if tabs[id]?.address == PlaceTabs.blank { close(id) }
    }
}
