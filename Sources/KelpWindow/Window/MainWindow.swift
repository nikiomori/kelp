import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit
import SwiftUI
import TerminalKit

/// The main window, built as Arc and Safari build theirs. One surface wraps around the editor area, which is a card
/// with rounded corners. The surface holds the sidebar with the projects and agents (where the traffic lights sit),
/// the window bar (which shows where you are and holds ⌘P), and the inspector. The first rows of the panels (search,
/// panel icons) line up with the card's tab strips. An auto-hidden panel (and a panel in focus mode) comes in over the
/// card instead, floating clear of the window's edges.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private static let edge: CGFloat = 4   // where the pointer rests at the side to bring a hidden panel
    /// The app this window shows. It is handed to the window's panels and editor areas.
    let app: AppModel
    let editors: EditorHost
    /// The chats, and a web page beside them, in the middle of the split.
    let halves: Halves, middle: NSSplitViewItem
    let inspector: InspectorController
    let sidebar: SidebarController
    let split = ShellSplit()
    private let surface: DropRoot
    /// The sidebar's side and the inspector's side of the window.
    let left: Side, right: Side
    var sides: [Side] { [left, right] }
    private var dockWatch: NSKeyValueObservation?
    /// Focus mode (⌃⌘Z) puts both panels away. They slide in while the pointer is at the window's edge.
    private(set) var inFocusMode = false {
        didSet { app.workbench.inFocusMode = inFocusMode }
    }
    lazy var bar = WindowBar(app: app)
    lazy var updatePill = UpdatePill(app: app)
    /// How the agents are, while their list is out of the window beside a page.
    lazy var agents = AgentsPills(app: app)
    /// The user's agent at the edge of a page that is alone in the window.
    lazy var agentTab = AgentTab(app: app, grip: halves.grip)
    /// The way back from a chat to the page.
    private(set) lazy var pageSwipe = PageSwipe(self)
    /// Back and Forward come after the sidebar's toggle, or after the agents' pills while they show.
    lazy var navAfterToggle = bar.nav.leadingAnchor.constraint(
        equalTo: sidebarToggle.trailingAnchor, constant: Metrics.iconGap)
    lazy var navAfterAgents = bar.nav.leadingAnchor.constraint(
        equalTo: agents.trailingAnchor, constant: Metrics.gap)
    let toggleRest = Debounce()
    /// While the update pill shows, the sidebar's toggle stays clear of it (a hidden view still holds constraints).
    lazy var clearOfPill = sidebarToggle.leadingAnchor.constraint(
        greaterThanOrEqualTo: updatePill.trailingAnchor, constant: Metrics.gap)
    /// While the update pill shows, who needs you (`AgentSummary`) starts after it. Below the sidebar's own row for
    /// it (`placeBar`), which places it beside Add Project while the projects bar is off.
    lazy var summaryClearOfPill = sidebar.summary.leadingAnchor.constraint(
        greaterThanOrEqualTo: updatePill.trailingAnchor, constant: Metrics.gap
    ).withPriority(750)
    /// Where the sidebar's toggle may start: after the traffic lights, or at the window's edge where they stood while
    /// the sidebar is put away (`followLights`). The toggle follows the sidebar's column as it opens and closes, and
    /// the workspace's name follows the toggle, so both move once, with the column, and never while the sidebar only
    /// slides in at the edge.
    var toggleFloor: NSLayoutConstraint?
    /// Holds the search at the window's centre while the chats have the window's middle to themselves.
    private(set) lazy var searchCentred = bar.search.centerXAnchor.constraint(equalTo: surface.centerXAnchor)
        .withPriority(WindowBar.centred)
    var keysWatch: NSKeyValueObservation?
    /// Where the sidebar stands while it is docked.
    let dock = SideDock()
    /// Where a panel that has no room beside the page lies.
    private(set) lazy var panelOver = PanelOver(inspector)
    /// Where the update pill starts: on the same floor as the toggle, so with the sidebar away it stands at the
    /// window's edge too, and the toggle and the name after it.
    var pillFloor: NSLayoutConstraint?
    /// The traffic lights' right end and left start, in the window.
    var lightsEnd: CGFloat = 69, lightsStart: CGFloat = 12
    /// Where AppKit put each traffic light, and where `placeLights` moved it.
    var lightPlaces: [ObjectIdentifier: (home: NSPoint, at: NSPoint)] = [:]
    var lightWatches: [NSObjectProtocol] = []
    /// The panel toggles stay fixed in the window bar's corners, whichever panels are open.
    let sidebarToggle = NSButton.titlebar(
        "sidebar.left", String(localized: "Sidebar"), tip: String(localized: "Show or hide the sidebar"))
    let inspectorToggle = NSButton.titlebar(
        "sidebar.right", String(localized: "Inspector"), tip: String(localized: "Show or hide the inspector"))

    /// The title stays set, because the Window menu, Mission Control and VoiceOver read it.
    private static func hideTitle(of window: NSWindow) {
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
    }

    init(app: AppModel) {
        let created = TitleBarWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        self.app = app
        editors = EditorHost(app: app)
        halves = Halves(editors)
        middle = NSSplitViewItem(viewController: halves)
        sidebar = SidebarController(app: app)
        inspector = InspectorController(app: app)
        // Both stand as far in from the window's edges, a little: the traffic lights ride in the sidebar's corner.
        let leftFloater = Floater(width: 260, inset: Metrics.gapTight, autosave: "sidebar.floatWidth")
        let rightFloater = Floater(width: 300, inset: Metrics.gapTight, autosave: "inspector.floatWidth")
        left = Side(Self.column(sidebar), sidebar, leftFloater, inner: .trailing, home: dock.slot)
        right = Side(Self.column(inspector), inspector, rightFloater, inner: .leading)
        surface = DropRoot(app: app)
        super.init(window: created)
        app.workbench.window = self   // whatever acts on the window reaches it through the workbench
        Self.hideTitle(of: created)
        left.widths = (220, Self.widestList)
        middle.minimumThickness = Wall.leastMiddle
        right.widths = (250, Self.widestPanel)
        right.item.isCollapsed = UserDefaults.standard.bool(forKey: "inspector.collapsed")
        [left.item, middle, right.item].forEach(split.addSplitViewItem)
        split.splitView.autosaveName = "main.split"
        let root = NSViewController()
        root.view = surface
        root.addChild(split)
        wireToggles()
        root.view.pin(split.view)
        dock.attach(sidebar.view, to: root.view, edge: halves.view.leadingAnchor)
        // The toggles go under their floaters: the inspector's stood half on its floater's border, and the sidebar's,
        // at the window's edge while the sidebar is away, would stand on the traffic lights of a sidebar sliding in,
        // which covers it as Dia's does. The update pill stands there too, so it goes under as well.
        let parts = [
            bar, sidebarToggle, bar.nav, updatePill, agents, left.floater, inspectorToggle, right.floater, left.edge,
            right.edge
        ]
        for part in parts {
            part.translatesAutoresizingMaskIntoConstraints = false
            root.view.addSubview(part)
        }
        left.floater.attach(leading: true)
        right.floater.attach(leading: false)
        for side in sides { side.edge.onEnter = { [weak self, unowned side] in self?.bring(side) } }
        let lights = measureLights(created)
        watchLights()
        let floor = sidebarToggle.leadingAnchor.constraint(
            greaterThanOrEqualTo: root.view.leadingAnchor, constant: lights + 12)
        let pillFloor = updatePill.leadingAnchor.constraint(equalTo: root.view.leadingAnchor, constant: lights + 12)
        (toggleFloor, self.pillFloor) = (floor, pillFloor)
        // The bar lies over the editor area only, because the sidebar and the inspector both run the window's full
        // height. With the sidebar away, the bar runs under the traffic lights. With the inspector away, it runs under
        // the inspector's toggle.
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.view.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: WindowBar.height),
            // The search sits at the window's centre, whichever side panels show (`WindowBar.centred`).
            searchCentred,
            bar.leadingAnchor.constraint(equalTo: editors.view.leadingAnchor),
            // A bar with too much in it lies over the page's, as a half's place is given (`Halves`).
            bar.trailingAnchor.constraint(equalTo: editors.view.trailingAnchor).withPriority(999),
            // The bar is as tall as the title bar, so the traffic lights and the toggles share a centre line. The
            // sidebar's toggle is over the sidebar's end with Back and Forward after it, or after the traffic lights
            // while the sidebar is away.
            floor,
            bar.nav.trailingAnchor.constraint(equalTo: editors.view.leadingAnchor, constant: -Card.gap).withPriority(
                600),
            bar.nav.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            sidebarToggle.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            pillFloor,
            updatePill.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            // The workspace's name starts over the editor area, or after Forward while the sidebar is away.
            bar.context.leadingAnchor.constraint(greaterThanOrEqualTo: bar.nav.trailingAnchor, constant: 12),
            bar.context.leadingAnchor.constraint(equalTo: editors.view.leadingAnchor, constant: 12).withPriority(700),
            // With the projects bar on, who needs you rides in the sidebar's part of the title bar: after the traffic
            // lights, which ride on the sidebar too, and a gap short of its toggle. It goes with the sidebar when the
            // sidebar goes. With the bar off, the sidebar's own place for it, beside Add Project, wins (`placeBar`):
            // under the window's own size (500), which the two places fighting grew by 44 pt at the bottom.
            sidebar.summary.centerYAnchor.constraint(equalTo: bar.centerYAnchor).withPriority(490),
            sidebar.summary.leadingAnchor.constraint(equalTo: sidebar.view.leadingAnchor, constant: lights + 12)
                .withPriority(700),
            sidebar.summary.trailingAnchor.constraint(equalTo: sidebarToggle.leadingAnchor, constant: -Metrics.gap)
                .withPriority(650),
            // At the editor card's right edge, as the sidebar's toggle is at its card's: the corners mirror.
            inspectorToggle.trailingAnchor.constraint(equalTo: root.view.trailingAnchor, constant: -Card.gap),
            inspectorToggle.centerYAnchor.constraint(equalTo: sidebarToggle.centerYAnchor),
            left.edge.leadingAnchor.constraint(equalTo: root.view.leadingAnchor),
            left.edge.widthAnchor.constraint(equalToConstant: Self.edge),
            // From the window's top: with the sidebar away, its corner is where the traffic lights were.
            left.edge.topAnchor.constraint(equalTo: root.view.topAnchor),
            left.edge.bottomAnchor.constraint(equalTo: root.view.bottomAnchor),
            right.edge.trailingAnchor.constraint(equalTo: root.view.trailingAnchor),
            right.edge.widthAnchor.constraint(equalToConstant: Self.edge),
            right.edge.topAnchor.constraint(equalTo: bar.bottomAnchor),
            right.edge.bottomAnchor.constraint(equalTo: root.view.bottomAnchor)
        ])
        created.contentViewController = root
        watchDock()
        created.title = String(localized: "Kelp")
        created.setFrameAutosaveName("main")
        created.delegate = self
        if created.frame.origin == .zero { created.center() }
        created.keepOnScreen()   // saved on a larger display
        track(owner: self) {
            app.worktree(app.workbench.mainWorkspaceId)
        } changed: { [weak self] _ in
            self?.updateTitle()
        }
        followPill(app)
        followHalves(app)
        track(owner: self) {
            app.themes.look
        } changed: { [weak self] look in
            self?.surface.show(look)
            self?.sides.forEach { $0.floater.show(look) }
        }
        // Each panel's button itself switches its auto-hide (decision 109): no menu or setting row for the same thing.
        for (side, setting) in [(left, SettingKeys.sidebarAutoHide), (right, SettingKeys.inspectorAutoHide)] {
            track(owner: self) {
                app.settings[setting]
            } changed: { [weak self, unowned side] in
                self?.setAutoHide(side, $0)
            }
        }
    }
    /// Keeps Workbench told whether the inspector is docked, however its column opens or closes (a toggle, focus mode,
    /// a narrow window, or its divider dragged shut).
    /// The two side toggles act on this window, and each one's tooltip names its command's key as it stands.
    private func wireToggles() {
        sidebarToggle.target = self
        sidebarToggle.action = #selector(toggleSidebarPanel)
        inspectorToggle.target = self
        inspectorToggle.action = #selector(toggleInspectorPanel)
        sidebarToggle.toolTip = app.extensions.hint(sidebarToggle.toolTip ?? "", "workbench.toggleSidebar")
        inspectorToggle.toolTip = app.extensions.hint(inspectorToggle.toolTip ?? "", "workbench.toggleInspector")
    }

    private func watchDock() {
        followScreen(app)
        dockWatch = right.item.observe(\.isCollapsed, options: [.initial, .new]) { [weak app] item, _ in
            let docked = !item.isCollapsed
            MainActor.assumeIsolated { app?.workbench.inspectorDocked = docked }   // AppKit sets it on the main thread
        }
    }
    /// Makes a panel's column. It holds the panel while the panel is docked. While the panel hides (auto-hide, focus
    /// mode), the panel is in its floater and the column stays collapsed.
    private static func column(_ panel: NSViewController) -> NSSplitViewItem {
        let slot = NSViewController()
        slot.view = NSView()
        slot.addChild(panel)
        slot.view.pin(panel.view)
        let item = NSSplitViewItem(viewController: slot)
        // Not by dragging its divider shut: a panel is in its column or away at its edge (its button), never just
        // gone. Kelp still closes the column itself (auto-hide, focus mode, a narrow window).
        item.canCollapse = false
        item.holdingPriority = Self.columnHold
        return item
    }
    /// Notes where the traffic lights start and end in `window`, and returns their end.
    private func measureLights(_ window: NSWindow) -> CGFloat {
        let edge = { (type: NSWindow.ButtonType, side: (NSRect) -> CGFloat) in
            window.standardWindowButton(type).map { side($0.convert($0.bounds, to: nil)) }
        }
        lightsEnd = edge(.zoomButton, \.maxX) ?? 69
        lightsStart = edge(.closeButton, \.minX) ?? 12
        return lightsEnd
    }
    required init?(coder: NSCoder) { fatalError() }

    func showWorkspace(_ id: String?) {
        // The inspector's panel follows the group too: a picture of what it showed leaves over what it shows next.
        let panel = inspector.panel
        let picture =
            id != app.workbench.mainWorkspaceId && editors.ownWindow(id) == nil ? panel.pictureForSwitch() : nil
        editors.show(id)
        if let picture { panel.leave(picture, shrinking: false) }   // shrunk, its rows ghosted over the new ones
        updateTitle()
        app.publishUIState()
    }

    /// Shows a page over the whole editor area (`Workbench.page`). Returns false when no extension makes it.
    func showPage(_ uri: String) -> Bool {
        guard let page = editors.showPage(uri) else { return false }
        window?.title = page.title
        app.publishUIState()
        return true
    }

    private func updateTitle() {
        let worktree = app.worktree(app.workbench.mainWorkspaceId)
        window?.title = app.groupName(worktree) ?? app.projectName(worktree?.repoId) ?? String(localized: "Kelp")
        editors.current?.showEdited()   // a workspace with unsaved files keeps saying so after a switch
    }

    /// Whether a screen that belongs to no project is shown (`TabProvider.ownScreen`), and whether the inspector, which
    /// is about the project, was open when it came (`setOwnScreen`).
    var onOwnScreen = false, inspectorWaits = false
    /// The last slide of the side columns (`slide`): only its end lets the widths it held go. While one runs, no column
    /// folds or opens from its fold: it would lose the width it had.
    var slideTurn = 0, isSliding = false

    /// In focus mode and with auto-hide, the pointer at an edge brings that side's panel in over the editor area. The
    /// editor area keeps its size, so terminals aren't resized and nothing reflows. Once the pointer leaves the panel
    /// for the rest of the window, the panel goes again. In focus mode ⌘S / ⌘E bring the panel in the same way, and
    /// with auto-hide they pin it.
    var peeking: Side?
    var peekWatches: [Any] = [], peekedAt = Date.distantPast
    /// True once the pointer has been over the panel since the panel came in (at once when it came from the edge, and
    /// after ⌘S once the pointer gets there).
    var peekReached = false
    /// In a window made so narrow that the chats would have less than 640 pt, the inspector steps aside, and it comes
    /// back once there is room again, as Mail's sidebar does (at 1000 pt the two side columns had half the window).
    /// This isn't saved, but opening or closing the inspector yourself is (`inspector.collapsed`). The split's own
    /// collapse-on-resize only acts on live resizes.
    func windowDidResize(_ notification: Notification) { followWall(resized: true) }

    /// The inspector's button and ⌘E do as the sidebar's do (`toggleSidebarPanel`): a panel is either in its column or
    /// away at the window's edge, where it comes in under the pointer. One that gave way to the pages, or to a narrow
    /// window, opens first, and so does one closed by an older Kelp.
    @objc func toggleInspectorPanel() {
        if onOwnScreen { return NSSound.beep() }
        toggle(right, SettingKeys.inspectorAutoHide)
    }
    /// The sidebar button and ⌘S put the sidebar away so that it still comes in at the window's left edge, as Dia's
    /// does (decision 109): hidden and auto-hide are one state, the setting, not two ways to the same thing. A sidebar
    /// left collapsed by an older Kelp opens first. The inspector does the same at the right edge.
    /// In a window too narrow for the list beside a page, it comes over the page, and goes again.
    @objc func toggleSidebarPanel() { toggle(left, SettingKeys.sidebarAutoHide) }
    private func toggle(_ side: Side, _ setting: Setting<Bool>) {
        if inFocusMode { return togglePeek(side) }
        if !shows(side), !hasRoom(for: side) {
            return side === left || hides(side) ? togglePeek(side) : NSSound.beep()
        }
        if side.autoHide { opened(side) } else if side.item.isCollapsed || gaveWay(side) { return open(side) }
        if !side.autoHide, letGo(side) { return }
        app.settings.set(setting, !side.autoHide)
    }
    /// Whether View's item hides the sidebar, by what choosing it does: a sidebar put away that peeks gets docked by
    /// it, so it says Show (`toggleSidebarPanel`).
    var sidebarShown: Bool { shows(left) }
    var inspectorShown: Bool { shows(right) }
    private func shows(_ side: Side) -> Bool {
        inFocusMode ? peeking === side : !side.autoHide && !side.item.isCollapsed && !gaveWay(side)
    }

    /// Leaves focus mode when quitting, or a screen with no inspector, so the panels come back first. Otherwise the
    /// split's autosave would start the next launch wrong.
    func leaveFocusMode() {
        endPeek(animated: false)
        if inspectorWaits, !inFocusMode { right.item.isCollapsed = false }   // put away for Agents Overview
        guard inFocusMode else { return }
        inFocusMode = false
        place()
        sides.forEach { $0.item.isCollapsed = $0.closedBefore }
        for toggle in onOwnScreen ? [sidebarToggle] : [sidebarToggle, inspectorToggle] {
            toggle.isHidden = false
            toggle.alphaValue = 1
        }
    }

    @objc func toggleFocusMode() {
        endPeek(animated: false)
        if inFocusMode {
            inFocusMode = false
            land(sides.map { ($0, $0.closedBefore) })
        } else {
            sides.forEach { $0.closedBefore = $0.item.isCollapsed || hides($0) }
            inFocusMode = true
            // The panels go to their floaters once the columns have closed over them. When they moved first, they
            // vanished and two empty columns slid shut.
            floatWidths()
            slide(sides.map { ($0, true) }) { [weak self] in self?.place() }
        }
        // The sidebar's stays, at the window's edge (`followLights`).
        fade(inspectorToggle, hidden: inFocusMode || onOwnScreen)
        followLights()
    }
    func windowDidBecomeKey(_ notification: Notification) { app.workbench.mainWindowBecameKey() }

    /// Closing the window quits the app (the daemon keeps agents running), after the unsaved-files question. Cancel
    /// keeps the window open.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }
}
