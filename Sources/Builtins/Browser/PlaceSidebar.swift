// The browser's side: the tabs and the folders, and the way to the agents at its foot. Hidden, its buttons stand at the
// start of the page's bar.
import AppKit
import Core
import DesignKit
import KelpKit

@MainActor
final class PlaceSidebar: NSView {
    unowned let place: BrowserPlace
    let scroll = SidebarScrollView(), list = FlippedView(), grip = SideGrip()
    let newTab = PlaceTab(), needs = TextButton("")
    private let toggle = IconButton(.symbol("sidebar.left"), tip: "", target: nil, action: nil)
    let agents = TextButton(String(localized: "Agents"), symbol: "chevron.left.forwardslash.chevron.right") {}
    var tabs: [String: PlaceTab] = [:], names: [String: GroupName] = [:]
    /// The plates of the tabs shown side by side, by the left one's id.
    var pairs: [String: FillStack] = [:]
    /// The line over the loose tabs, a private space's name for them, and where a first tile can be dropped.
    let line = FillStack(), heading = SectionHeading(String(localized: "Private Tabs")),
        firstTile = PlaceEmptyTile()
    /// Marks where what is dragged would stand.
    lazy var landing = pairPlate()
    /// The tab in front that the list was last scrolled to.
    var revealed: String?
    /// What is dragged.
    var lift: Lift?
    /// The tab that was in front when one was pressed: the page a tab dropped over it is shown beside.
    var pressedOver: String?
    /// The spaces at the side's foot.
    let spaces = PlaceSpaceRow()
    /// The hidden side slides out over the page from the window's edge, on a card of its own.
    private let plate: NSView, rim = EdgeWatch()
    private(set) var peeking = false
    static let narrowest = Metrics.sourceList, widest: CGFloat = 420, usual = Metrics.settingField

    init(_ place: BrowserPlace) {
        self.place = place
        plate = place.app.workbench.placeCard()
        super.init(frame: .zero)
        let app = place.app
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        toggle.onClick = { [weak self] in self?.place.toggleSide() }
        toggle.toolTip = app.extensions.hint(String(localized: "Show or Hide the Sidebar"), "workbench.toggleSidebar")
        needs.onClick = { app.workbench.showNextNeedingAttention() }
        needs.contentTintColor = .textOrange
        agents.onClick = { app.workbench.switchPlace() }
        agents.toolTip = app.extensions.hint(String(localized: "Back to the agents"), "browser.switch")
        newTab.onClick = { [weak self] in self?.place.newTab() }
        newTab.showNew()
        newTab.items = { [weak self] in self?.newTabMenu() }
        grip.onDrag = { [weak self] at in self?.place.all.sideWidth = Double(at.x) }
        rim.onEnter = { [weak self] in self?.peek(true) }
        rim.onLeave = { [weak self] in self?.peek(false) }
        spaces.onPick = { [weak self] in self?.place.all.current = $0 }
        spaces.adds = { [weak self] in self?.addMenu() }
        spaces.downloads = { [weak self] in self?.showDownloads(from: $0) }
        spaces.closed = { [weak self] in self?.closedMenu() }
        spaces.items = { [weak self] in self?.menu(ofSpace: $0) }
        for part in [place.pane, place.beside.card, place.beside.grip, plate, rim, scroll, grip, spaces] as [NSView] {
            addSubview(part)
        }
        for button in [toggle, needs, agents] as [NSView] { addSubview(button) }
        line.fill = .separatorColor
        heading.leadingInset = Metrics.gapWide
        landing.fill = .fillRest
        for part in [landing, line, heading, firstTile, newTab] as [NSView] { list.addSubview(part) }
        scroll.swiped = { [weak self] way in
            if let place = self?.place { place.all.step(way, past: place.shut) }
        }
        track(owner: self) { [weak place] in
            place?.all.spaces.map { space in
                let shut = place?.isShut(space.id) == true
                return [
                    space.id, shut ? String(localized: "\(space.name), locked") : space.name,
                    shut ? "lock" : space.icon, space.id == place?.all.current ? "1" : "",
                    // What its menu shows, which is made anew then.
                    "\([space.locks == true, space.ownLogins == true, space.times == nil])"
                        + (OtherMacs.of(app).folder?.path ?? "")
                ]
            } ?? []
        } changed: { [weak self] in
            self?.spaces.show($0)
        }
        track(owner: self) { [weak place] in
            Values(
                place?.all, place?.live.mapValues { $0.sound }, place?.live.mapValues { $0.loading },
                place?.folders.shown, place?.feeds.reads, place?.picked,
                BrowserMarks.driven(nil, app).mapValues { [$0.session, String(describing: $0.hold)] })
        } changed: { [weak self] _ in
            self?.update()
        }
        track(owner: self) { [weak place] in
            place?.tabs.pages.map { SiteIcons.of(app).icon($0.address) }
        } changed: { [weak self] _ in
            self?.update()
        }
        followExtensions()
        registerForDraggedTypes([.URL])
        track(owner: self) { [weak place] in
            Downloads.of(app).glance(place?.shut ?? [])
        } changed: { [weak self] in
            self?.spaces.show(downloads: $0)
        }
        track(owner: self) {
            Session.needingYou(app).filter { $0.shownStatus != .done }.count
        } changed: { [weak self] in
            self?.needs.title = $0 == 1 ? String(localized: "1 needs you") : String(localized: "\($0) need you")
            self?.needs.isHidden = $0 == 0
            self?.needsLayout = true
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var hiddenSide: Bool { place.all.sideHidden == true }
    private var side: CGFloat {
        min(max(place.all.sideWidth.map { CGFloat($0) } ?? Self.usual, Self.narrowest), Self.widest)
    }

    /// A tab's row, for a test to drag.
    func row(_ id: String) -> PlaceTab? { tabs[id] }

    // MARK: places

    override func layout() {
        super.layout()
        let bar = Metrics.titleBar, inset = Metrics.gapWide, button = Metrics.iconButton
        let start = place.app.workbench.titleBarStart
        toggle.frame = NSRect(x: start, y: ((bar - button) / 2).rounded(), width: button, height: button)
        if !hiddenSide { peeking = false }
        let away = hiddenSide, left = away ? inset : side
        for part in [scroll, spaces] as [NSView] { part.isHidden = away && !peeking }
        grip.isHidden = away
        rim.isHidden = !away
        plate.isHidden = !away || !peeking
        // Hidden, the page goes up under the window's own buttons, and its bar begins after them.
        let top = away ? max(((bar - TextSize.of(Metrics.contentBar)) / 2).rounded(), 0) : Metrics.gapWide
        let room = away ? placeButtons(after: toggle.frame.maxX + Metrics.gap) - left : 0
        for (index, page) in place.pages.pages.enumerated() { page.placeBar.room = index == 0 ? room : 0 }
        place.beside.lay(
            in: NSRect(
                x: left, y: top, width: max(bounds.width - left - inset, 0), height: max(bounds.height - top - inset, 0)
            ))
        place.command?.frame = bounds
        place.glance?.frame = place.pane.frame
        guard !away else { return layoutPeek(under: bar) }
        grip.frame = NSRect(x: side - Metrics.gapTight, y: 0, width: Metrics.gapWide, height: bounds.height)
        let foot = placeFoot(from: inset)
        scroll.frame = NSRect(x: 0, y: bar, width: side - Metrics.gapTight, height: max(foot - bar, 0))
        arrange(animated: false)
    }

    /// With the side hidden, who needs the user and the way to the agents follow the toggle. Returns where they end.
    private func placeButtons(after start: CGFloat) -> CGFloat {
        var x = start
        for button in [needs, agents] where !button.isHidden {
            let width = ceil(button.fittingSize.width), high = Metrics.control
            button.frame = NSRect(x: x, y: ((Metrics.titleBar - high) / 2).rounded(), width: width, height: high)
            x += width + Metrics.gap
        }
        return x
    }

    /// The hidden side's list over the page, or out of the window's edge.
    private func layoutPeek(under bar: CGFloat) {
        let inset = Metrics.gapWide, line = Metrics.control
        let card = NSRect(x: peeking ? inset : -side, y: bar, width: side, height: max(bounds.height - bar - inset, 0))
        plate.frame = card
        rim.frame =
            peeking
            ? card.insetBy(dx: -inset, dy: -inset) : NSRect(x: 0, y: bar, width: Metrics.gapTight, height: card.height)
        spaces.frame = NSRect(
            x: card.minX + inset, y: card.maxY - line - inset, width: side - 2 * inset, height: line)
        scroll.frame = NSRect(
            x: card.minX, y: card.minY + inset, width: side - Metrics.gapTight,
            height: max(spaces.frame.minY - card.minY - 2 * inset, 0))
        arrange(animated: false)
    }

    func peek(_ on: Bool) {
        guard on != peeking, hiddenSide, lift == nil else { return }
        peeking = on
        if !on { place.picked = [] }
        for part in [plate, scroll, spaces] as [NSView] where on { part.fadeIn(Motion.base) }
        needsLayout = true
    }

    /// A click beside the tabs ends the picking of several.
    override func mouseDown(with event: NSEvent) {
        place.picked = []
        super.mouseDown(with: event)
    }

    /// Lays the command bar over the whole place, or a link's page over the one in front.
    func cover(with view: NSView) {
        addSubview(view)
        needsLayout = true
        view.fadeIn(Motion.fast)
    }

    /// The browser comes on screen: what was left unused since goes.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (place.folders.onScreen, place.feeds.onScreen) = (window != nil, window != nil)
        if window != nil { place.closeUnused() } else { endDrag() }
    }

    /// Puts the agents' buttons at the side's foot. Returns where the room for the rest ends.
    private func placeFoot(from edge: CGFloat) -> CGFloat {
        let high = Metrics.control, y = bounds.height - Metrics.gapWide - high
        func wide(_ button: NSView) -> CGFloat { ceil(button.fittingSize.width) }
        agents.frame = NSRect(x: edge, y: y, width: wide(agents), height: high)
        needs.frame = NSRect(x: side - edge - wide(needs), y: y, width: wide(needs), height: high)
        spaces.frame = NSRect(x: edge, y: y - high - Metrics.gapWide, width: side - 2 * edge, height: high)
        return spaces.frame.minY - Metrics.gapWide
    }
}
