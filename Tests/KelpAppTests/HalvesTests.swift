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

extension OneAtATime {
    @MainActor @Suite(.serialized) struct TwoHalves {
        @Test func theWallGoesWithThePointerAndStaysWhereItIsLetGo() throws {
            let rig = try HalvesRig(), grip = rig.main.halves.grip
            defer { rig.end() }
            rig.see(.both)
            let start = rig.wall
            #expect(rig.page.width == rig.main.editors.view.frame.width - 2 * Card.gap)   // their cards are alike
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
            #expect(rig.wall == start && rig.main.halves.own.isEmpty)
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

        /// The window keeps its size whatever shows in it, and both halves have their least in a small one too.
        @Test(arguments: [1800, 1440, 1032] as [CGFloat]) func theWindowStaysAsItIs(width: CGFloat) throws {
            let rig = try HalvesRig(width: width)
            defer { rig.end() }
            let frame = rig.window.frame
            for sight in [Sight.both, .web, .both, .chats, .web, .chats, .both] {
                rig.see(sight)
                #expect(rig.window.frame == frame, "\(sight)")
                let corner = try #require(
                    rig.main.halves.view.subviews.first { $0.identifier == Banner.anchor })
                let panels = rig.main.right.item.isCollapsed ? 0 : rig.main.right.column.frame.width
                let end = width - panels - Card.gap
                #expect(!corner.isHiddenOrHasHiddenAncestor)   // banners come over what shows, at its end
                #expect(abs(corner.convert(corner.bounds, to: nil).maxX - end) <= 1)
                guard sight == .both else { continue }
                #expect(rig.main.editors.view.frame.width >= Wall.leastChat + 2 * Card.gap)
                #expect(rig.page.width >= PageRoom.least)
            }
        }

        /// A window too narrow for both halves stays as it is all the same, with its list and panels away or not.
        @Test(arguments: [(500, true), (780, false), (800, false), (860, false), (920, false)] as [(CGFloat, Bool)])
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

        /// Beside the chats alone, a list pulled wider leaves the panels where they are. The next change of the window
        /// has them step aside.
        @Test func panelsDontStepAsideUnderTheHand() throws {
            let rig = try HalvesRig(width: 1250), main = rig.main
            defer { rig.end() }
            main.split.splitView.setPosition(390, ofDividerAt: 0)
            rig.lay()
            main.split.onDivider()
            #expect(rig.bench.sight == .chats && main.editors.view.frame.width < Wall.leastAlone)
            #expect(!main.right.item.isCollapsed)
            rig.window.setContentSize(NSSize(width: 1240, height: 900))
            #expect(main.right.item.isCollapsed)
        }

        /// Where nothing is left for the panels, their key changes nothing: a column would be gone again at once.
        @Test func panelsWithNoRoomDontOpen() throws {
            let rig = try HalvesRig(width: 1100), main = rig.main
            defer { rig.end() }
            rig.window.setContentSize(NSSize(width: 700, height: 700))
            rig.see(.both)
            #expect(main.halves.isAside)
            main.toggleInspectorPanel()
            #expect(main.halves.isAside && main.right.item.isCollapsed && !main.isSliding)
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
            func helps() -> Bool { Help.guide(rig.app.extensions).contains("## Web pages and your agents") }
            #expect(!rig.main.bar.sight.isHidden && helps())
            rig.app.extensions.setEnabled("kelp.browser", false)
            defer { rig.app.extensions.setEnabled("kelp.browser", true) }
            #expect(try await waitFor { rig.bench.sight == .chats && rig.main.bar.sight.isHidden })
            rig.lay()
            #expect(
                rig.main.halves.page == nil && !rig.main.editors.view.isHidden && !rig.main.sidebar.cut.isOn && !helps()
            )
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

        /// Where the icon of each of the list's rows stands in the window, and whether it is all there is of the row.
        private func icons(_ rig: HalvesRig) -> [(place: NSRect, isAlone: Bool)] {
            [rig.main.sidebar, rig.main.sidebar.chats].compactMap { $0?.outline }.flatMap { list in
                (0..<list.numberOfRows).compactMap { row in
                    (list.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell).map {
                        ($0.slot.convert($0.slot.bounds, to: nil), $0.showsIconAlone)
                    }
                }
            }
        }

        @Test func theListIsCutToItsIconsWhileThePageNeedsTheRoom() async throws {
            let rig = try HalvesRig(width: 1100), side = rig.main.left, list = rig.main.sidebar
            defer { rig.end() }
            #expect(try await waitFor { icons(rig).count == 4 })   // Agents Overview, the project and its chats
            rig.lay()
            let wide = side.column.frame.width, card = try #require(list.listCard), whole = icons(rig)
            #expect(!list.cut.isOn && whole.count == 4 && whole.allSatisfy { !$0.isAlone })
            #expect(card.frame.width == wide - Card.gap)
            rig.see(.both)
            #expect(list.cut.isOn && side.column.frame.width == SidebarController.cutWidth && card.frame.width == 64)
            #expect(icons(rig).map(\.place) == whole.map(\.place) && icons(rig).allSatisfy(\.isAlone))
            let edge = card.convert(card.bounds, to: nil).maxX
            #expect(whole.allSatisfy { $0.place.maxX < edge } && list.addProject?.alphaValue == 0)

            // Under the pointer it opens over what is beside it, and every icon stays where it was.
            let chats = rig.main.editors.view.frame, spot = whole[2].place
            rig.hand.point(NSPoint(x: spot.midX, y: spot.midY))
            #expect(!list.cut.isOpen)   // not as the pointer only passes
            #expect(try await waitFor { list.cut.isOpen })
            rig.lay()
            #expect(card.frame.width == wide - Card.gap && card.isOver && rig.main.dock.shadow != nil)
            #expect(icons(rig).map(\.place) == whole.map(\.place) && icons(rig).allSatisfy { !$0.isAlone })
            #expect(rig.main.editors.view.frame == chats && list.addProject?.alphaValue == 1)
            rig.hand.point(NSPoint(x: 700, y: 400), from: NSPoint(x: spot.midX, y: spot.midY))
            #expect(try await waitFor { !list.cut.isOpen && !card.isOver })
            #expect(card.frame.width == 64 && rig.main.dock.shadow == nil && icons(rig).allSatisfy(\.isAlone))

            rig.window.setContentSize(NSSize(width: 1800, height: 900))
            rig.lay()
            #expect(!list.cut.isOn && side.column.frame.width == wide && icons(rig).allSatisfy { !$0.isAlone })
            rig.see(.web)   // alone, a page has the room, whatever the window's width
            #expect(list.cut.isOn)
            rig.see(.chats)
            #expect(!list.cut.isOn && side.column.frame.width == wide && card.frame.width == wide - Card.gap)
        }

        /// Alone, an icon says what the name and its light do in the whole list, a folded project's too, and the counts
        /// over the list are numbers.
        @Test func theIconsSayHowTheChatsAre() async throws {
            let rig = try HalvesRig(width: 1100), list = rig.main.sidebar
            defer {
                list.collapsed = []
                rig.end()
            }
            func marks() -> [AgentStatus?] {
                (0..<list.outline.numberOfRows).map { row in
                    let cell = list.outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCell
                    let mark = cell?.slot.allSubviews(of: StatusMark.self).first
                    return mark?.isHidden == false ? mark?.status : nil
                }
            }
            (rig.app.sessions[0].status, rig.app.sessions[1].status) = (.waiting, .working)
            #expect(try await waitFor { marks() == [nil, nil, .waiting, nil] })   // Agents Overview, Atlas, its chats
            rig.see(.both)
            #expect(marks() == [nil, nil, .waiting, .working])
            list.foldProject("p:r1")
            #expect(try await waitFor { marks() == [nil, .waiting] })
            rig.app.sessions[0].status = .paused
            #expect(try await waitFor { marks() == [nil, .working] })
            rig.see(.chats)
            #expect(marks() == [nil, nil])
        }

        /// Over the icons a count that has no room goes whole: one whose chat just finished, with the name it says
        /// then, was cut through.
        @Test func aCountOverTheIconsIsNeverCutThrough() async throws {
            let rig = try HalvesRig(width: 1100), list = rig.main.sidebar
            defer { rig.end() }
            func counts() -> [SummaryKind] {
                rig.lay()
                return list.summary.allSubviews(of: SummarySegment.self).filter { !$0.isHidden }.map(\.kind)
            }
            rig.app.sessions[1].status = .working
            #expect(try await waitFor { counts() == [.working] })
            rig.see(.both)
            var done = rig.app.sessions[0]
            (done.status, done.unread, done.statusAt) = (.done, true, Date(timeIntervalSinceNow: -60))
            rig.app.sessions[0] = done
            var seen: Set<[SummaryKind]> = []
            #expect(
                try await waitFor {
                    seen.insert(counts())
                    return list.outline.allSubviews(of: StatusMark.self).contains { $0.status == .done }
                })
            await mainActorTurns()
            seen.insert(counts())
            #expect(seen == [[.working]])
            rig.see(.chats)   // with the room, it says who has finished
            #expect(counts() == [.working, .done])
        }

        /// A window that changes in one step (tiled, zoomed) takes the room from the halves and then from the list,
        /// which comes back as wide as it was, and so does the wall to where it was put.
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
            for (width, list) in [(1440, SidebarController.cutWidth), (1800, wide[0])] as [(CGFloat, CGFloat)] {
                rig.window.setContentSize(NSSize(width: width, height: 900))
                rig.lay()
                #expect(sides.map(\.column.frame.width) == [list, wide[1]])
            }
            #expect(rig.wall == start)
        }

        /// A click on an icon is one on its row: in the whole list the icon under the pointer turns into ✕ or the fold.
        @Test func anIconAloneNeverClosesItsChat() async throws {
            let rig = try HalvesRig(), list = rig.main.sidebar
            defer { rig.end() }
            #expect(try await waitFor { icons(rig).count == 4 })
            rig.lay()
            let spot = icons(rig)[2].place, at = NSPoint(x: spot.midX, y: spot.midY)
            let cell = try #require(list.outline.view(atColumn: 0, row: 2, makeIfNecessary: true) as? SidebarCell)
            cell.showHoverControls(true)
            #expect(try await waitFor { rig.hand.hit(at) === cell.action })
            rig.see(.web)   // with the pointer there
            #expect(rig.hand.hit(at)?.isDescendant(of: list.outline) == true && rig.hand.hit(at) !== cell.action)
            cell.showHoverControls(false)
            cell.showHoverControls(true)
            cell.showAction()   // what comes once the pointer rests
            #expect(cell.action.isHidden && rig.hand.hit(at) !== cell.action)
            // Beside the card the window is the page's.
            #expect(rig.hand.hit(NSPoint(x: 150, y: at.y))?.isDescendant(of: rig.main.halves.view) == true)
        }

        /// A name is typed in its row: the list opens for it, and closes once it has it.
        @Test func aNameIsTypedInTheOpenedList() async throws {
            let rig = try HalvesRig(width: 1100), list = rig.main.sidebar
            defer { rig.end() }
            rig.see(.both)
            #expect(try await waitFor { list.node("p:r1") != nil })
            #expect(list.startRename("r1", project: true) && list.cut.isOpen)
            let cell = try #require(list.outline.view(atColumn: 0, row: 1, makeIfNecessary: false) as? SidebarCell)
            #expect(cell.title.isEditable && !cell.showsIconAlone)
            list.leaveCut()
            #expect(list.cut.isOpen)
            rig.window.makeFirstResponder(nil)
            #expect(try await waitFor { list.renaming == nil && !list.cut.isOpen })
        }

        /// A sidebar put away stays away, whole, until it's back. The list is as wide then as it was.
        @Test(arguments: [false, true]) func aSidebarPutAwayIsWhole(focusMode: Bool) async throws {
            let rig = try HalvesRig(width: 1100)
            func away() {
                if focusMode { return rig.main.toggleFocusMode() }
                rig.app.settings.set(SettingKeys.sidebarAutoHide, !rig.main.left.autoHide)
            }
            defer {
                rig.app.settings.set(SettingKeys.sidebarAutoHide, false)
                rig.end()
            }
            rig.main.split.splitView.setPosition(260, ofDividerAt: 0)
            rig.see(.both)
            #expect(rig.main.sidebar.cut.isOn)
            away()
            #expect(try await waitFor(5) { rig.main.left.item.isCollapsed && !rig.main.sidebar.cut.isOn })
            rig.see(.web)
            #expect(!rig.main.sidebar.cut.isOn && !rig.main.sidebar.view.isHidden)   // whole, for when it slides in
            away()
            #expect(try await waitFor(5) { rig.main.sidebar.cut.isOn && !rig.main.left.item.isCollapsed })
            #expect(try await waitFor(5) { rig.main.left.column.frame.width == SidebarController.cutWidth })
            #expect(try await waitFor(5) { !rig.main.isSliding })
            rig.see(.chats)
            #expect(!rig.main.sidebar.cut.isOn && rig.main.left.column.frame.width == 260)
        }

        // MARK: the keys

        /// The half with the keys is what the commands are for, and only its bar is at full strength.
        @Test func theKeysSayWhichHalfTheCommandsAreFor() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            rig.see(.both)
            rig.bench.showWeb()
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
