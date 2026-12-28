// The panel of the browser's tabs, in the window's inspector: the tabs and the folders, and the spaces at its foot.
import AppKit
import Core
import DesignKit
import KelpKit

@MainActor
final class PlaceSidebar: NSView {
    unowned let place: BrowserPlace
    let scroll = SidebarScrollView(), list = FlippedView(), newTab = PlaceTab()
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
    /// The spaces at the panel's foot.
    let spaces = PlaceSpaceRow()

    init(_ place: BrowserPlace) {
        self.place = place
        super.init(frame: .zero)
        let app = place.app
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        newTab.onClick = { [weak self] in self?.place.comeToNewTab() }
        newTab.showNew()
        newTab.items = { [weak self] in self?.newTabMenu() }
        spaces.onPick = { [weak self] in self?.place.all.current = $0 }
        spaces.adds = { [weak self] in self?.addMenu() }
        spaces.downloads = { [weak self] in self?.showDownloads(from: $0) }
        spaces.closed = { [weak self] in self?.closedMenu() }
        spaces.items = { [weak self] in self?.menu(ofSpace: $0) }
        for part in [scroll, spaces] as [NSView] { addSubview(part) }
        keepFromAgents()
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
                place?.live.mapValues { $0.pageWatch.state },
                place?.folders.shown, place?.feeds.reads, place?.picked, app.workbench.inPlace,
                app.workbench.webHasKeys,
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
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    /// A tab's row, for a test to drag.
    func row(_ id: String) -> PlaceTab? { tabs[id] }

    // MARK: places

    override func layout() {
        super.layout()
        let inset = Metrics.gapWide, high = Metrics.control
        spaces.frame = NSRect(
            x: inset, y: bounds.height - inset - high, width: max(bounds.width - 2 * inset, 0), height: high)
        scroll.frame = NSRect(x: 0, y: inset, width: bounds.width, height: max(spaces.frame.minY - 2 * inset, 0))
        arrange(animated: false)
    }

    /// A click beside the tabs ends the picking of several.
    override func mouseDown(with event: NSEvent) {
        place.picked = []
        super.mouseDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followSight()
    }
    override func viewDidHide() {
        super.viewDidHide()
        followSight()
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        followSight()
    }
    /// Whether the list is in sight: its panel is the open one.
    var isSeen: Bool { window != nil && !isHiddenOrHasHiddenAncestor }
    /// The panel comes in sight, and what was left unused since goes. Out of sight nothing is picked, or it would close
    /// with the tab in front.
    private func followSight() {
        let isSeen = isSeen
        (place.folders.onScreen, place.feeds.onScreen) = (isSeen, isSeen)
        if isSeen { return place.closeUnused() }
        endDrag()
        place.picked = []
    }
}

/// The inspector's panel with it. The browser is made with the panel when it isn't there yet.
@MainActor
final class TabsPanel: NSViewController {
    private let place: BrowserPlace
    init(_ place: BrowserPlace) {
        self.place = place
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func loadView() { view = place.side }
}
