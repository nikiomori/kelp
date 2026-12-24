// What stands beside a page in the browser: a chat with an agent, or a note. It belongs to the page's tab, and comes
// and goes with it.
import AppKit
import DesignKit
import KelpKit
import WorkbenchKit

@MainActor
final class PlaceBeside {
    private unowned let place: BrowserPlace
    let card: NSView
    let grip = SideGrip()
    private(set) var panel: BesidePanel?
    /// Those of other tabs, as they were left.
    private var kept: [String: BesidePanel] = [:]
    private var room = NSRect.zero
    static let narrowest = Metrics.settingField, usual = Metrics.codeCardWidth

    init(_ place: BrowserPlace) {
        self.place = place
        card = place.app.workbench.placeCard()
        grip.onDrag = { [weak self] x in
            guard let self else { return }
            self.place.all.besideWidth = Double(max(room.maxX - x, Self.narrowest))
        }
        track(owner: self) { [weak self] in
            Values(self?.wanted, self?.panel?.content.uri)
        } changed: { [weak self] _ in
            self?.follow()
        }
    }

    /// What the tab in front has beside it, or the one it's shown side by side with. A chat that ended for good, or
    /// that isn't known yet, isn't there.
    private var wanted: String? {
        let tabs = place.tabs, pair = tabs.front.map(tabs.unit) ?? []
        guard let uri = pair.compactMap({ tabs[$0]?.beside }).first else { return nil }
        return TabURI.scheme(uri) != "session" || place.app.session(TabURI.body(uri)) != nil ? uri : nil
    }

    func follow() {
        let uri = wanted, used = Set(place.all.pages.compactMap(\.beside))
        kept = kept.filter { used.contains($0.key) }
        guard uri != panel?.content.uri else { return }
        panel?.removeFromSuperview()
        panel = uri.flatMap { uri in
            kept[uri] ?? BesidePanel(uri, app: place.app) { [weak self] in self?.place.closeBeside() }
        }
        if let uri, let panel {
            kept[uri] = panel
            card.pin(panel)
        }
        card.superview?.needsLayout = true   // not `place.side`: this runs while the side is being made
    }

    var held: [TabContent] { kept.values.map(\.content) }

    /// Shares the room between the page and what is beside it.
    func lay(in room: NSRect) {
        self.room = room
        for part in [card, grip] as [NSView] { part.isHidden = panel == nil }
        guard panel != nil else { return place.pane.frame = room }
        let gap = Metrics.gapWide, most = max(room.width - gap - Self.narrowest, room.width / 2)
        let width = min(place.all.besideWidth.map { CGFloat($0) } ?? Self.usual, most).rounded()
        let left = max(room.width - gap - width, 0)
        place.pane.frame = NSRect(x: room.minX, y: room.minY, width: left, height: room.height)
        card.frame = NSRect(x: room.minX + left + gap, y: room.minY, width: width, height: room.height)
        grip.frame = NSRect(x: room.minX + left, y: room.minY, width: gap, height: room.height)
    }

    /// Whether the user types there: what the keys do is for it then.
    var hasFocus: Bool { (card.window?.firstResponder as? NSView)?.isDescendant(of: card) == true }
}

/// A chat or a note with its bar: what it is, a chat's own control, and the ways to the agents and away.
@MainActor
final class BesidePanel: NSView {
    let content: TabContent
    private let icon = NSImageView(), name = NSTextField(labelWithString: ""), ring = EdgeGlow.pane()
    private var control: TabControl? { (content as? SwitchingTab)?.control }
    /// Under this width a chat's control is its one icon, so the name keeps its room.
    private static let narrow = Metrics.codeCardWidth

    init?(_ uri: String, app: AppModel, onClose: @escaping () -> Void) {
        guard let content = app.workbench.content(of: uri) else { return nil }
        self.content = content
        super.init(frame: .zero)
        name.font = .ui(TextSize.body, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let go = IconButton(.symbol("arrow.up.forward.app"), tip: String(localized: "Show with the Agents")) {
            if TabURI.scheme(uri) == "session" { return app.workbench.focus(session: TabURI.body(uri)) }
            app.workbench.leavePlace()
            app.workbench.open(uri)
        }
        let close = IconButton(.symbol("xmark"), tip: String(localized: "Close (⌘W)")) { onClose() }
        let bar = Bar.content([icon, name], (control.map { [$0.wide, $0.narrow] } ?? []) + [go, close])
        let line = NSBox()
        line.boxType = .separator
        let column = NSStackView(views: [bar, line, content.view])
        (column.orientation, column.spacing, column.alignment) = (.vertical, 0, .width)
        pin(column)
        pin(ring)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            icon.heightAnchor.constraint(equalToConstant: Metrics.iconSlot)
        ])
        track(owner: self) { [content] in
            Values(content.title, content.badge)
        } changed: { [weak self] _ in
            self?.show()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show() {
        let asks = content.badge?.attention
        // The only files that stand here are notes: one is called what it's about.
        let isNote = TabURI.scheme(content.uri) == "file"
        icon.image = isNote ? .symbol("note.text") : content.icon
        name.stringValue = isNote ? (content.title as NSString).deletingPathExtension : content.title
        name.textColor = asks == .needsYou ? .textOrange : .labelColor
        ring.show(asks, breathing: asks == .needsYou)
    }
    override func layout() {
        control?.fit(small: bounds.width < Self.narrow)
        super.layout()
    }
}

extension BrowserPlace {
    var recent: [(id: String, name: String, site: String, icon: NSImage)] {
        // Ten rows: the one in front, and those the keys 1 to 9 pick.
        tabs.recent.prefix(10).map { page in
            let pair = tabs.unit(page.id).compactMap { tabs[$0] }
            let names = pair.map { page in
                let site = SiteIcons.site(page.address)
                guard !page.title.isEmpty else { return site ?? String(localized: "New Tab") }
                return BrowserHistory.name(page.title, on: site) ?? page.title
            }
            let site = pair.count > 1 ? nil : SiteIcons.site(page.address)
            return (page.id, names.joined(separator: " + "), site ?? "", side.icon(page))
        }
    }
    func show(_ tab: String) { if tabs[tab] != nil { tabs.front = tab } }

    /// The chat on screen beside the page.
    var chat: String? {
        guard let uri = beside.panel?.content.uri, TabURI.scheme(uri) == "session" else { return nil }
        return TabURI.body(uri)
    }

    /// Shows a chat or a note beside a tab, the one in front if none is named.
    func show(beside uri: String, on id: String? = nil) {
        guard let id = id ?? tabs.front else { return }
        tabs.set(beside: uri, on: id)
        beside.follow()
        if id == tabs.front { beside.panel?.content.focus() }
    }

    /// The chat goes on with the other agents, and the note is kept.
    func closeBeside() {
        guard let content = beside.panel?.content else { return }
        Task {
            if let note = content as? SavableTab, await !note.close() { return }
            replace(content.uri, with: nil)
            beside.follow()
            focus()
        }
    }

    var held: [TabContent] { beside.held }

    func away(_ gone: Bool) { pages.pages.forEach { $0.floatWatched(gone) } }

    func replace(_ uri: String, with new: String?) {
        for space in all.spaces.indices {
            for page in all.spaces[space].tabs.pages where page.beside == uri {
                all.spaces[space].tabs.set(beside: new, on: page.id)
            }
        }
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

    /// Puts one of two pages side by side back among the tabs. An empty one just goes.
    func closeHalf(_ tab: BrowserTab) {
        guard let id = id(of: tab), let split = tabs.split(id) else { return }
        let other = split.left == id ? split.right : split.left
        tabs.unsplit(id)
        tabs.front = other
        if tabs[id]?.address == PlaceTabs.blank { close(id) }
    }
}
