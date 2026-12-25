import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// A web page beside the chats: the wall between them, and the chats' list as a strip.

@Test(arguments: [(1800, 862, true), (1440, 682, true), (1180, 481, false)] as [(CGFloat, CGFloat, Bool)])
@MainActor func bothHalvesAreAsWideAtFirst(window: CGFloat, middle: CGFloat, opens: Bool) {
    let wall = Wall(window: window, list: 220, strip: 78, panels: 296)
    #expect(wall.middle == middle && wall.opensList(middle) == opens)
    let left = middle - (opens ? 220 : 78), right = window - 296 - middle
    #expect(left == right)
}

/// Pulled too far, a half goes. Until then it keeps its least, and the list turns into a strip before the chats do.
@Test(
    arguments: [
        (327, .web, 424, false), (328, .both, 424, false), (619, .both, 619, false), (620, .both, 620, true),
        (836, .both, 836, true), (914, .both, 836, true), (915, .chats, 836, true)
    ] as [(CGFloat, Sight, CGFloat, Bool)])
@MainActor func theWallsPlaceSaysWhatIsInSight(x: CGFloat, sight: Sight, stands: CGFloat, opens: Bool) {
    let wall = Wall(window: 1440, list: 220, strip: 78, panels: 296)
    #expect(wall.sight(at: x) == sight && wall.stands(x) == stands && wall.opensList(x) == opens)
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct TwoHalves {
        @Test func theWallGoesWithThePointerAndStaysWhereItIsLetGo() throws {
            let rig = try HalvesRig(), grip = rig.main.halves.grip
            defer { rig.end() }
            rig.see(.both)
            let start = rig.wall
            #expect(abs(rig.page.width - (rig.main.editors.view.frame.width - Card.gap)) <= 1)
            #expect(rig.hand.hit(grip.spot()) === grip && grip.accessibilityRole() == .splitter)

            let from = grip.spot(), to = NSPoint(x: from.x + 100, y: from.y),
                chats = try #require(rig.main.editors.current)
            let wide = chats.view.frame.width
            grip.mouseDown(with: rig.hand.event(.leftMouseDown, from))
            grip.mouseDragged(with: rig.hand.event(.leftMouseDragged, to))
            rig.lay()
            #expect(rig.wall == start + 100 && rig.page.minX == start + 100)
            #expect(chats.view.frame.width == wide)   // a long chat is laid out once, at the end
            grip.mouseUp(with: rig.hand.event(.leftMouseUp, to))
            rig.lay()
            #expect(rig.wall == start + 100 && chats.view.frame.width == wide + 100)

            rig.bench.showPanel("git.changes")   // another panel doesn't move it, nor going alone and back
            rig.see(.web)
            rig.see(.both)
            #expect(rig.wall == start + 100)
            grip.onStep(-1)
            rig.lay()
            #expect(rig.wall == start - 20)
            // The second click of two centres it. The hand shakes a little before it lets go.
            let at = grip.spot(), shaken = NSPoint(x: at.x + 2, y: at.y)
            grip.mouseDown(with: rig.hand.event(.leftMouseDown, at, clicks: 2))
            grip.mouseDragged(with: rig.hand.event(.leftMouseDragged, shaken))
            grip.mouseUp(with: rig.hand.event(.leftMouseUp, shaken, clicks: 2))
            rig.lay()
            #expect(rig.wall == start && rig.main.halves.place == nil)
        }

        /// Pulled to an end, a half goes, and pulled on in the same go it is back. A step from an end comes back too.
        @Test(arguments: [(200, Sight.web), (1450, .chats)] as [(CGFloat, Sight)])
        func aHalfGoesWhenItIsPulledShut(x: CGFloat, sight: Sight) throws {
            let rig = try HalvesRig(), grip = rig.main.halves.grip
            defer { rig.end() }
            rig.see(.both)
            let start = rig.wall, from = grip.spot()
            grip.mouseDown(with: rig.hand.event(.leftMouseDown, from))
            grip.mouseDragged(with: rig.hand.event(.leftMouseDragged, NSPoint(x: x, y: from.y)))
            rig.lay()
            #expect(rig.bench.sight == sight)
            grip.mouseDragged(with: rig.hand.event(.leftMouseDragged, from))
            rig.lay()
            #expect(rig.bench.sight == .both && rig.wall == start)
            grip.mouseDragged(with: rig.hand.event(.leftMouseDragged, NSPoint(x: x, y: from.y)))
            grip.mouseUp(with: rig.hand.event(.leftMouseUp, NSPoint(x: x, y: from.y)))
            rig.lay()
            #expect(rig.bench.sight == sight && (rig.main.editors.view.isHidden == (sight == .web)))
            #expect((rig.main.halves.page != nil) == (sight == .web))
            rig.see(.both)
            #expect(rig.wall == start)
        }

        /// The window keeps its size whatever shows in it, down to where both halves have just their least (1032: a
        /// strip of 78, halves of 346 and 308, and a panel of 300).
        @Test(arguments: [1800, 1440, 1032] as [CGFloat]) func theWindowStaysAsItIs(width: CGFloat) throws {
            let rig = try HalvesRig(width: width)
            defer { rig.end() }
            let frame = rig.window.frame
            for sight in [Sight.both, .web, .both, .chats, .web, .chats, .both] {
                rig.see(sight)
                #expect(rig.window.frame == frame, "\(sight)")
                let corner = try #require(
                    rig.main.halves.view.subviews.first { $0.identifier == Banner.anchor })
                let end = rig.main.right.column.convert(rig.main.right.column.bounds, to: nil).minX - Card.gap
                #expect(!corner.isHiddenOrHasHiddenAncestor)   // banners come over what shows, at its end
                #expect(abs(corner.convert(corner.bounds, to: nil).maxX - end) <= 1)
                guard sight == .both else { continue }
                #expect(rig.main.editors.view.frame.width >= Wall.leastChats)
                #expect(rig.page.width >= Wall.leastWeb - Card.gap)
            }
        }

        /// A window too narrow for both halves stays as it is all the same, with its list and panels away or not.
        @Test(arguments: [(500, true), (780, false)] as [(CGFloat, Bool)])
        func aNarrowWindowStaysAsItIs(width: CGFloat, away: Bool) throws {
            let rig = try HalvesRig(width: 1100)
            defer { rig.end() }
            if away { for side in rig.main.sides { side.item.isCollapsed = true } }
            rig.window.setContentSize(NSSize(width: width, height: 700))
            rig.lay()
            let frame = rig.window.frame
            for sight in [Sight.both, .web, .chats] {
                rig.see(sight)
                #expect(rig.window.frame == frame, "\(sight)")
            }
        }

        /// The window's own buttons move over for an update that is ready, and the page's bar with them.
        @Test func thePagesBarMakesRoomForAnUpdate() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            rig.see(.web)
            rig.main.left.item.isCollapsed = true
            rig.lay()
            let place = try #require(rig.bench.place), toggle = rig.main.sidebarToggle, was = toggle.spot(),
                room = place.clear
            rig.app.updates.arrived(.init(version: "9.9", notes: nil)) {}
            #expect(try await waitFor { toggle.spot().x > was.x })
            #expect(place.clear.start == room.start + toggle.spot().x - was.x)
        }

        /// The next launch shows the halves and their wall as they were left.
        @Test(arguments: [Sight.both, .web]) func theHalvesComeBackAsTheyWereLeft(sight: Sight) throws {
            let before = try HalvesRig()
            before.see(.both)
            before.main.halves.grip.onStep(-1)
            before.lay()
            let wall = before.wall
            before.see(sight)
            before.end()
            let rig = try HalvesRig()
            defer {
                rig.see(.chats)
                rig.end()
            }
            #expect(rig.bench.sight == .chats)   // until the extensions that bring pages are there
            rig.main.restoreHalves()
            rig.lay()
            #expect(rig.bench.sight == sight)
            rig.see(.both)
            #expect(rig.wall == wall)
        }

        /// With the browser turned off, the chats have the window to themselves, with no way to a page left over.
        @Test func onlyTheChatsAreThereWithoutTheBrowser() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            rig.see(.web)
            func helps() -> Bool { Help.guide(rig.app.extensions).contains("## A web page beside your chats") }
            #expect(!rig.main.bar.sight.isHidden && helps())
            rig.app.extensions.setEnabled("kelp.browser", false)
            defer { rig.app.extensions.setEnabled("kelp.browser", true) }
            #expect(try await waitFor { rig.bench.sight == .chats && rig.main.bar.sight.isHidden })
            rig.lay()
            #expect(rig.main.halves.page == nil && !rig.main.editors.view.isHidden && rig.main.strip == nil && !helps())
            #expect(
                try await waitFor {
                    let inspector = rig.main.inspector
                    return inspector.sites.sites.isEmpty && !inspector.panels.contains { $0.id == BrowserPlace.panel }
                })
            rig.bench.see(.both)
            #expect(rig.bench.sight == .chats)
        }

        /// Agents Overview has no panels of a project, but beside a page they stay: its tabs are among them.
        @Test func thePanelsStayForOverviewBesideAPage() async throws {
            let rig = try HalvesRig(), panels = rig.main.right.item
            defer { rig.end() }
            rig.bench.show(page: TabURI.overview)
            #expect(try await waitFor { panels.isCollapsed && !rig.main.isSliding })
            rig.see(.both)
            #expect(try await waitFor { !panels.isCollapsed && !rig.main.isSliding })
            rig.see(.chats)
            #expect(try await waitFor { panels.isCollapsed && !rig.main.isSliding })
        }

        // MARK: the chats' list

        private static let rows = ["New Chat", "Agents Overview", "Atlas", "Chat s1", "Chat s2"]

        @Test func theListIsAStripWhileThePageNeedsTheRoom() async throws {
            let rig = try HalvesRig(width: 1100), list = rig.main.left
            defer { rig.end() }
            let wide = list.column.frame.width
            #expect(rig.main.strip == nil)
            rig.see(.both)
            let strip = try #require(rig.main.strip)
            #expect(list.column.frame.width == AgentsStrip.width && list.panel.isHidden)
            #expect(try await waitFor { strip.rows.compactMap { $0.accessibilityLabel() } == Self.rows })
            rig.lay()
            #expect(strip.rows.allSatisfy { $0.frame.height == StripRow.height })

            // Under the pointer it opens over what is beside it, and every row stays where it was.
            let places = strip.rows.map(\.frame.minY), chats = rig.main.editors.view.frame
            strip.open(true)
            rig.lay()
            #expect(strip.frame.width == wide - Card.gap && strip.rows.map(\.frame.minY) == places)
            #expect(rig.main.editors.view.frame == chats)
            strip.open(false)

            rig.window.setContentSize(NSSize(width: 1800, height: 900))
            rig.lay()
            #expect(rig.main.strip == nil && !list.panel.isHidden && list.column.frame.width == wide)
            rig.see(.web)   // alone, a page has the room, whatever the window's width
            #expect(rig.main.strip != nil)
            rig.see(.chats)
            #expect(rig.main.strip == nil && list.column.frame.width == wide)
        }

        /// Open, the strip says how each chat is, in whole words.
        @Test func theOpenStripSaysHowTheChatsAre() async throws {
            let rig = try HalvesRig(width: 1100)
            defer { rig.end() }
            (rig.app.sessions[0].status, rig.app.sessions[1].status) = (.waiting, .working)
            rig.see(.both)
            let strip = try #require(rig.main.strip), key = rig.app.extensions.keyText("workspace.new") ?? ""
            strip.open(true)
            #expect(
                try await waitFor {
                    rig.lay()
                    return strip.rows.map(\.words.stringValue) == [key, "", "", "Needs you", "Working"]
                })
            for label in strip.rows.map(\.words) {
                #expect(label.cell?.expansionFrame(withFrame: label.bounds, in: label) == .zero)
            }
        }

        /// A window that changes in one step (tiled, zoomed) takes the room from the halves, not from the panels, and
        /// the wall comes back to where it was put.
        @Test(arguments: [nil, 900] as [CGFloat?]) func thePanelsKeepTheirWidths(wall: CGFloat?) throws {
            let rig = try HalvesRig(), sides = rig.main.sides, grip = rig.main.halves.grip
            defer { rig.end() }
            rig.see(.both)
            if let wall {
                let from = grip.spot(), to = NSPoint(x: from.x + wall - rig.wall, y: from.y)
                grip.mouseDown(with: rig.hand.event(.leftMouseDown, from))
                grip.mouseDragged(with: rig.hand.event(.leftMouseDragged, to))
                grip.mouseUp(with: rig.hand.event(.leftMouseUp, to))
                rig.lay()
            }
            let wide = sides.map(\.column.frame.width), start = rig.wall
            #expect(wall == nil || start == wall)
            for width in [1440, 1800] as [CGFloat] {
                rig.window.setContentSize(NSSize(width: width, height: 900))
                rig.lay()
                #expect(sides.map(\.column.frame.width) == wide)
            }
            #expect(rig.wall == start)
        }

        /// A chat chosen in the strip comes beside the page that was alone.
        @Test func aChatInTheStripComesBesideThePage() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            rig.see(.web)
            let strip = try #require(rig.main.strip)
            #expect(try await waitFor { strip.rows.count == Self.rows.count })
            rig.lay()
            let row = try #require(strip.rows.first { $0.accessibilityLabel()?.hasPrefix("Chat s2") == true })
            #expect(!row.isOn)
            rig.hand.click(row.spot())
            #expect(rig.bench.sight == .both && !rig.bench.webHasKeys)
            #expect(try await waitFor { rig.bench.focusedTab == TabURI.session("s2") })
            rig.see(.web)
            #expect(rig.bench.focusedTab == nil)
            let same = try #require(
                rig.main.strip?.rows.first { $0.accessibilityLabel()?.hasPrefix("Chat s2") == true })
            rig.hand.click(same.spot())   // the one the chats' half still shows
            #expect(rig.bench.sight == .both)
        }

        /// A right-click in the strip gives that chat's own menu: not of the one in front, and with its row in the list
        /// out of sight.
        @Test func aRightClickInTheStripIsThatChatsMenu() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            rig.app.sessions[1].unread = true
            rig.see(.web)
            #expect(try await waitFor { rig.main.strip?.rows.count == Self.rows.count })
            func items(_ chat: String) throws -> [String] {
                let row = try #require(rig.main.strip?.rows.first { $0.accessibilityLabel()?.hasPrefix(chat) == true })
                let menu = try #require(row.menu(for: rig.hand.event(.rightMouseDown, .zero)))
                menu.delegate?.menuNeedsUpdate?(menu)
                return menu.items.map(\.title)
            }
            let read = try items("Chat s1"), unread = try items("Chat s2")
            #expect(read.contains("Mark as Unread") && !unread.contains("Mark as Unread"))
            #expect(unread.contains("Restart") && unread.contains("Close Chat"))
        }

        /// The strip has no room to type a name in: a sheet asks for it.
        @Test func theStripAsksForANameInASheet() async throws {
            let rig = try HalvesRig(width: 1100)
            rig.window.orderFrontRegardless()   // a window never on screen gets no sheet
            defer { rig.end() }
            rig.see(.both)
            #expect(try await waitFor { rig.main.strip?.rows.count == Self.rows.count })
            #expect(rig.main.sidebar.startRename("r1", project: true))
            let asking = { NSApp.windows.first { $0.attachedSheet != nil } }
            #expect(try await waitFor(10) { asking() != nil })
            let parent = try #require(asking()), sheet = try #require(parent.attachedSheet)
            #expect(sheet.contentView?.allSubviews(of: NSTextField.self).contains { $0.stringValue == "Atlas" } == true)
            parent.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        }

        /// A sidebar put away stays away: no strip takes its place until it's back. The list is as wide then as it was.
        @Test(arguments: [false, true]) func aSidebarPutAwayHasNoStrip(focusMode: Bool) async throws {
            let rig = try HalvesRig(width: 1100)
            func away() { if focusMode { rig.main.toggleFocusMode() } else { rig.main.toggleSidebarPanel() } }
            defer {
                rig.app.settings.set(SettingKeys.sidebarAutoHide, false)
                rig.end()
            }
            rig.main.split.splitView.setPosition(260, ofDividerAt: 0)
            rig.see(.both)
            #expect(rig.main.strip != nil)
            away()
            #expect(try await waitFor(5) { rig.main.left.item.isCollapsed && rig.main.strip == nil })
            rig.see(.web)
            #expect(rig.main.strip == nil && !rig.main.sidebar.view.isHidden)   // whole, for when it slides in
            away()
            #expect(try await waitFor(5) { rig.main.strip != nil && !rig.main.left.item.isCollapsed })
            #expect(try await waitFor(5) { rig.main.left.column.frame.width == AgentsStrip.width })
            #expect(try await waitFor(5) { !rig.main.isSliding })
            rig.see(.chats)
            #expect(rig.main.strip == nil && rig.main.left.column.frame.width == 260)
        }

        // MARK: the keys

        /// The half with the keys is what the commands are for, and only its bar is at full strength.
        @Test func theKeysSayWhichHalfTheCommandsAreFor() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            rig.bench.showWeb()
            rig.lay()
            let place = try #require(rig.bench.place as? BrowserPlace)
            place.restore()
            #expect(rig.bench.placeInFront && rig.bench.editor == nil && place.pages.hasKeys)
            rig.bench.showChats()
            #expect(!rig.bench.placeInFront && rig.bench.editor != nil)
            rig.window.makeFirstResponder(place.frontPage?.web)
            #expect(rig.bench.webHasKeys)
            let field = NSTextView()
            rig.main.editors.view.addSubview(field)
            rig.window.makeFirstResponder(field)
            #expect(!rig.bench.webHasKeys)
            #expect(try await waitFor { !place.pages.hasKeys })
        }

        /// ⌘T is a tab where the page has the keys and a terminal where the chats do, and its menu item says which.
        @Test(arguments: [
            ("terminal.new", "New Tab", "New Terminal"), ("workspace.newGroup", "New Private Tab", "New Group")
        ]) func aKeyIsForTheHalfThatHasThem(command: String, there: String, here: String) throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            let item = rig.delegate.item(try #require(rig.app.extensions.command(command)))
            func title() -> String {
                #expect(rig.delegate.validateMenuItem(item))
                return item.title
            }
            #expect(title() == here)
            rig.bench.showWeb()
            #expect(title() == there)
            let place = try #require(rig.bench.place as? BrowserPlace), tabs = place.tabs.pages.count
            rig.delegate.runCommand(item)
            // It asks what goes in the tab, or has one.
            #expect((place.command != nil) != (place.tabs.pages.count > tabs))
            place.closeCommand()
            rig.bench.showChats()
            #expect(title() == here)
        }
    }
}
