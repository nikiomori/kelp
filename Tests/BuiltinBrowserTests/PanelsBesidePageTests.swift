import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The inspector beside a web page: the pages' tabs among its panels, their sites under its icons, and the icons alone.

/// The tabs lead the panels' icons until the user gives them a place.
@MainActor
@Test(
    arguments: [
        ([], 0), (["files", "git.changes"], 0), (["files", "browser.tabs"], 1)
    ] as [([String], Int)])
func theTabsLeadTheIcons(order: [String], at place: Int) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    app.settings.apply([SettingKeys.panelOrder.key: .array(order.map(JSONValue.string))])
    #expect(PanelSpec.ordered(app).firstIndex { $0.id == BrowserPlace.panel } == place)
}

/// The tabs aren't what opens by itself while no panel was ever chosen.
@MainActor @Test func theFirstPanelIsOneOfTheProjects() {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    app.settings.apply([SettingKeys.panelOrder.key: .array([])])
    let inspector = InspectorController(app: app)
    inspector.panels = PanelSpec.ordered(app)
    app.workbench.inspectorPanel = ""
    #expect(inspector.panels.first?.id == BrowserPlace.panel && inspector.shown?.id == inspector.panels[1].id)
    app.workbench.inspectorPanel = BrowserPlace.panel
    #expect(inspector.shown?.id == BrowserPlace.panel)
}

/// Under the icons stand the pinned pages and the few seen last, in the list's order. The one in front is always there.
@MainActor
@Test(
    arguments: [
        (10, "a", ["p", "q", "a", "f", "e", "d"]), (3, "a", ["p", "q", "a"]), (3, "q", ["p", "q", "f"]),
        (1, "a", ["a"]), (0, "a", [])
    ] as [(Int, String, [String])])
func onlyAFewSitesStandUnderTheIcons(room: Int, front: String, want: [String]) {
    _ = testHome
    let place = BrowserPlace(AppModel(builtins: Builtins.tested), away: true)
    var tabs = PlaceTabs()
    for (index, id) in ["p", "q", "a", "b", "c", "d", "e", "f"].enumerated() {
        var page = PlaceTabs.Page(id: id, address: "https://\(id).example/")
        if index < 2 { page.pinnedAt = page.address }
        page.seen = Date(timeIntervalSinceReferenceDate: Double(index))
        tabs.pages.append(page)
    }
    tabs.pages.append(PlaceTabs.Page(id: "new", address: PlaceTabs.blank))
    tabs.front = front
    place.tabs = tabs
    #expect(Set(place.sites(room).map(\.id)) == Set(want))
    let order = place.tabs.pages.map(\.id)
    #expect(place.sites(room).map(\.id) == order.filter(want.contains))
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PanelsBesideAPage {
        private func icon(_ panel: String, _ rig: HalvesRig) throws -> NSButton {
            let inspector = rig.main.inspector
            return try #require(zip(inspector.panels, inspector.buttons).first { $0.0.id == panel }?.1)
        }

        /// A second click on the open panel's icon closes it, and the icons stay. What is beside it gets the room, and
        /// the panel comes back as wide as it was.
        @Test func aSecondClickLeavesTheIconsAlone() async throws {
            let rig = try HalvesRig(), inspector = rig.main.inspector, side = rig.main.right
            defer { rig.end() }
            let wide = side.column.frame.width, files = try icon("files", rig), git = try icon("git.changes", rig)
            #expect(files.state == .on)
            click(files)
            #expect(try await waitFor { side.column.frame.width == InspectorController.iconColumn })
            #expect(inspector.panel.isHidden && files.state == .off && rig.bench.panelBeside == nil)
            let halves = rig.main.halves.view.convert(rig.main.halves.view.bounds, to: nil)
            let edge = rig.window.frame.width - InspectorController.iconColumn
            #expect(halves.maxX == edge - rig.main.split.splitView.dividerThickness)
            #expect(rig.hand.hit(git.spot()) === git)
            click(git)
            #expect(try await waitFor { side.column.frame.width == wide })
            #expect(!inspector.panel.isHidden && git.state == .on && rig.bench.panelBeside == "git.changes")
        }

        /// Put away at the window's edge, the inspector comes in whole. Back in its column, the icons stand alone as
        /// they did before.
        @Test(arguments: [false, true], [false, true])
        func theIconsAreAloneAgainAfterwards(focusMode: Bool, whileItSlides: Bool) async throws {
            let rig = try HalvesRig(), inspector = rig.main.inspector, side = rig.main.right
            func away() { if focusMode { rig.main.toggleFocusMode() } else { rig.main.toggleInspectorPanel() } }
            defer {
                rig.app.settings.set(SettingKeys.inspectorAutoHide, false)
                rig.end()
            }
            let wide = side.column.frame.width
            click(try icon("files", rig))
            #expect(try await waitFor { side.column.frame.width == InspectorController.iconColumn })
            away()
            #expect(side.folded == InspectorController.iconColumn)   // it goes as it is, not opened whole on the way
            #expect(try await waitFor(5) { inspector.view.superview === side.floater.box })
            rig.main.peek(side)
            rig.lay()
            #expect(!inspector.isClosed && !inspector.panel.isHidden && inspector.view.frame.width == wide)
            away()
            #expect(try await waitFor(5) { inspector.view.superview === side.column && inspector.isClosed })
            #expect(try await waitFor { side.column.frame.width == InspectorController.iconColumn })
            if whileItSlides { #expect(rig.main.isSliding) } else { #expect(try await waitFor { !rig.main.isSliding }) }
            click(try icon("files", rig))
            #expect(try await waitFor { side.column.frame.width == wide })
        }

        /// Icons in a row have no room of their own to stay in, so a second click leaves the panel as it is.
        @Test(arguments: ["top", "bottom"]) func aSecondClickInARowDoesNothing(icons: String) throws {
            let rig = try HalvesRig(icons: icons), wide = rig.main.right.column.frame.width
            defer { rig.end() }
            click(try icon("files", rig))
            #expect(!rig.bench.iconsAlone)
            rig.lay()
            #expect(rig.main.right.column.frame.width == wide && !rig.main.inspector.panel.isHidden)
            #expect(rig.main.inspector.sites.isHidden)   // nor for the sites
        }

        /// A click on a site gives its page the window, whatever panel is open, and the tabs' own list comes beside it.
        /// With that open they aren't there twice.
        @Test func aSitesIconShowsItsPage() async throws {
            let daemon = try await AppRig(files: [:]), rig = try HalvesRig(), sites = rig.main.inspector.sites
            defer { rig.end() }
            let place = try #require(rig.bench.makePlace() as? BrowserPlace)
            place.restore()
            let blank = try #require(place.tabs.front)
            let whales = place.tabs.open("about:blank#whales"), dunes = place.tabs.open("about:blank#dunes")
            place.tabs.pin(whales, tile: true)
            place.tabs.front = blank
            #expect(sites.sites.isEmpty)   // which tabs there are isn't known yet
            rig.app.daemon.use(daemon.client)
            await rig.app.uiState.load()
            #expect(try await waitFor { sites.sites.map(\.id) == [whales, dunes] })
            #expect(!sites.isHidden && place.live.isEmpty && rig.bench.sight == .chats)   // no page loads for it
            rig.lay()
            let icons = sites.icons.arrangedSubviews.compactMap { $0 as? PanelIcon }
            #expect(
                icons.allSatisfy { $0.state == .off }
                    && sites.icons.convert(sites.icons.bounds, to: nil).maxY
                        < rig.main.inspector.selector.convert(rig.main.inspector.selector.bounds, to: nil).minY
            )
            #expect(rig.hand.click(icons[1].spot()) === icons[1])
            #expect(rig.bench.sight == .web && place.tabs.front == dunes && rig.bench.webHasKeys)
            #expect(place.live[dunes] != nil && rig.bench.inspectorPanel == BrowserPlace.panel)
            #expect(icons[0].menu(for: rig.hand.event(.rightMouseDown, .zero))?.items.isEmpty == false)
            #expect(try await waitFor { sites.isHidden })
            click(try icon("git.changes", rig))
            #expect(try await waitFor { !sites.isHidden && sites.sites.map(\.isOn) == [false, true] })

            rig.see(.chats)
            sites.onPick(whales, true)   // with ⌥ it comes beside the chats, and their panel stays
            #expect(rig.bench.sight == .both && place.tabs.front == whales && rig.bench.webHasKeys)
            #expect(rig.bench.inspectorPanel == "git.changes")
        }

        /// For who has no pages yet the browser isn't made, until New Tab under the icons: its field comes over the
        /// chats, which stay in sight.
        @Test func theBrowserWaitsForItsFirstPage() async throws {
            let daemon = try await AppRig(files: [:]), rig = try HalvesRig(), sites = rig.main.inspector.sites
            defer { rig.end() }
            rig.app.daemon.use(daemon.client)
            await rig.app.uiState.load()
            rig.lay()
            #expect(try await waitFor { !sites.isHidden })
            #expect(!sites.follows && rig.bench.place == nil)
            #expect(rig.hand.click(sites.add.spot()) === sites.add)
            let place = try #require(rig.bench.place as? BrowserPlace)
            #expect(place.command != nil && rig.bench.sight == .chats)
            place.closeCommand()
        }

        /// A name is typed in the list alone. While the list is closed, or another panel is open, a site's menu doesn't
        /// offer it, and a folder made there keeps its first name.
        @Test(arguments: [false, true]) func aNameIsTypedOnlyWhereItIsSeen(closed: Bool) async throws {
            let rig = try HalvesRig(), place = try #require(rig.bench.makePlace() as? BrowserPlace)
            defer { rig.end() }
            place.restore()
            let whales = place.tabs.open("about:blank#whales")
            func offers() -> Bool { place.menu(for: whales)?.items.contains { $0.title == "Rename Tab" } == true }
            rig.bench.showPanel(BrowserPlace.panel)
            #expect(try await waitFor { offers() })
            if closed { rig.bench.setPanel(open: false) } else { rig.bench.showPanel("files") }
            #expect(try await waitFor { !offers() })
            let keys = rig.window.firstResponder
            place.side.newFolder(with: [whales])
            let folder = try #require(place.tabs[whales]?.group)
            #expect(place.side.names[folder]?.naming == nil && rig.window.firstResponder === keys)
        }

        /// A page that has the window has its tabs beside it. Another panel opened there says which project it's about,
        /// as nothing else does then.
        @Test func aPageAloneHasItsTabsBesideIt() async throws {
            let rig = try HalvesRig(width: 2300), inspector = rig.main.inspector
            defer { rig.end() }
            func title() -> [String] { rig.main.right.panel.allSubviews(of: NSTextField.self).map(\.stringValue) }
            rig.see(.both)
            #expect(try await waitFor { title().contains("Files") })
            click(try icon("files", rig))
            #expect(try await waitFor { inspector.isClosed })
            rig.see(.web)
            #expect(try await waitFor { !inspector.isClosed && title().contains("Tabs") })
            #expect(rig.bench.panelBeside == BrowserPlace.panel)
            click(try icon("files", rig))
            #expect(try await waitFor { title().contains("Files · Atlas") })
        }

        /// A panel with no room beside the page comes over it from its icon, as wide as it was, and nothing moves. The
        /// icons stay where they stand. It goes once the pointer has left it, by its icon, and with Esc.
        @Test(arguments: ["pointer", "icon", "Esc"]) func aPanelComesOverThePage(goes way: String) async throws {
            let rig = try HalvesRig(width: 1600), main = rig.main, inspector = main.inspector, side = main.right
            defer { rig.end() }
            let wide = side.column.frame.width, git = try icon("git.changes", rig)
            rig.see(.both)
            #expect(side.folded != nil && main.dock.isAside && rig.page.width == Wall.desktop)
            let page = rig.page, wall = rig.wall, spot = git.spot()
            #expect(rig.hand.click(spot) === git)
            rig.lay()
            let over = main.panelOver, card = inspector.card
            #expect(over.isUp && !inspector.panel.isHidden && git.state == .on && card.isOver)
            #expect(rig.page == page && rig.wall == wall && git.spot() == spot)
            let place = card.convert(card.bounds, to: nil)
            #expect(place.maxX == page.maxX && place.width == wide - InspectorController.iconColumn)
            let inside = NSPoint(x: rig.window.frame.width - wide + 40, y: 400), bar = NSPoint(x: inside.x, y: 890)
            #expect(rig.hand.hit(inside)?.isDescendant(of: inspector.view) == true)
            #expect(rig.hand.hit(bar)?.isDescendant(of: over) != true)   // the page's own bar

            let files = try icon("files", rig)
            #expect(rig.hand.click(files.spot()) === files && over.isUp && files.state == .on)
            main.pointerMoved(to: inside)
            switch way {
            case "icon": rig.hand.click(files.spot())
            case "Esc": inspector.cancelOperation(nil)
            default:
                main.peekedAt = .distantPast
                main.pointerMoved(to: NSPoint(x: 700, y: 400))
            }
            #expect(!over.isUp && main.peeking == nil && rig.page == page)
            #expect(try await waitFor { over.isHidden && inspector.view.superview === side.home })
            rig.lay()
            #expect(inspector.isClosed && files.state == .off && files.spot().x == spot.x && !rig.bench.panelClosed)
        }

        /// The panels' key has the panel stay beside the page, also one that came over it, until it is pressed again.
        @Test func theKeyKeepsThePanelBesideThePage() throws {
            let rig = try HalvesRig(width: 1600), main = rig.main, side = main.right, wide = side.column.frame.width
            defer { rig.end() }
            rig.see(.both)
            click(try icon("files", rig))
            #expect(main.panelOver.isUp)
            main.toggleInspectorPanel()
            rig.lay()
            #expect(!main.panelOver.isUp && main.panelOver.isHidden && main.peeking == nil)
            #expect(side.column.frame.width == wide && !main.inspector.isClosed && !main.inspector.isOver)
            #expect(rig.page.maxX == rig.window.frame.width - wide - Card.gap)
            main.toggleInspectorPanel()
            rig.lay()
            #expect(side.folded != nil && main.inspector.isClosed)
        }

        /// The web needs no project, so its tabs show without one.
        @Test func theTabsNeedNoProject() async throws {
            let rig = try HalvesRig(project: false), inspector = rig.main.inspector
            defer { rig.end() }
            rig.bench.showPanel("files")
            #expect(try await waitFor { inspector.panel.isHidden })
            rig.bench.showPanel(BrowserPlace.panel)
            #expect(try await waitFor { !inspector.panel.isHidden })
            #expect(inspector.built(BrowserPlace.panel)?.view.superview === inspector.panel)
        }
    }
}

extension Workbench {
    /// The panel in its column beside the editors, if one is: not hidden, only peeking, or down to its icons.
    var panelBeside: String? { inspectorDocked && !iconsAlone ? inspectorPanel : nil }
}
