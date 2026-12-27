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
                rig.main.halves.page == nil && !rig.main.editors.view.isHidden && !rig.main.dock.isAside && !helps()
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

        /// Beside a page the list goes out of the window, all of it, and the page starts at the window's edge.
        @Test func theListLeavesTheWindowToThePage() async throws {
            let rig = try HalvesRig(width: 1100), main = rig.main, dock = main.dock, side = main.left
            defer { rig.end() }
            let wide = side.column.frame.width, card = try #require(main.sidebar.listCard)
            let button = main.sidebarToggle.placeInWindow, close = try #require(main.lights.first)
            #expect(!dock.isAside && dock.hitTest(NSPoint(x: 100, y: 400)) != nil)
            for sight in [Sight.both, .web] {
                rig.see(sight)
                #expect(dock.isAside && dock.isOut && side.column.frame.width == 0 && main.halves.edge == 0)
                #expect(try await waitFor { dock.isHidden })
                #expect(rig.hand.hit(NSPoint(x: 100, y: 400))?.isDescendant(of: main.halves.view) == true)
                // The traffic lights stay, and the button after them.
                #expect(!close.isHidden && !main.sidebarToggle.isHidden)
                #expect(main.sidebarToggle.placeInWindow.x == main.lightsEnd + 12 + main.sidebarToggle.frame.width / 2)
            }
            #expect(rig.page.minX == Card.gap)   // alone, from edge to edge
            rig.see(.chats)
            #expect(!dock.isAside && !dock.isHidden && side.column.frame.width == wide)
            #expect(card.frame.width == wide - Card.gap && main.sidebarToggle.placeInWindow == button)
            #expect(try await waitFor { !card.isOver && dock.shadow == nil })
        }

        /// The pointer that rests at the window's edge off the agent's tab, or on the button, brings the list back over the page, as wide
        /// as it was and with its names. It goes once the pointer has left it, and nothing beside it moves.
        @Test(arguments: [false, true]) func thePointerBringsTheList(byButton: Bool) async throws {
            let rig = try HalvesRig(width: 1100), main = rig.main, dock = main.dock
            defer { rig.end() }
            let wide = main.left.column.frame.width, card = try #require(main.sidebar.listCard)
            rig.see(.web)
            #expect(try await waitFor { dock.isHidden })
            let page = rig.page, spot = byButton ? main.sidebarToggle.spot() : NSPoint(x: 1, y: 200)
            rig.hand.point(spot)
            #expect(dock.isOut)   // not as the pointer only passes
            rig.hand.point(NSPoint(x: 700, y: 400), from: spot)
            let left = Date()
            #expect(try await waitFor { Date().timeIntervalSince(left) > 3 * Motion.edgeRest } && dock.isOut)
            rig.hand.point(spot)
            #expect(try await waitFor { !dock.isOut && main.peeking === main.left })
            rig.lay()
            #expect(!dock.isHidden && dock.frame.width == wide && card.isOver && dock.shadow != nil)
            #expect(rig.page == page && !main.lights.contains(where: \.isHidden))
            #expect(rig.hand.hit(NSPoint(x: 100, y: 400))?.isDescendant(of: dock) == true)
            #expect(rig.hand.hit(main.sidebarToggle.spot()) === main.sidebarToggle)   // a click there has it stay
            func moves(to at: NSPoint) { main.pointerMoved(to: at) }
            main.peekedAt = .distantPast
            moves(to: NSPoint(x: 100, y: 400))
            #expect(!dock.isOut)
            moves(to: NSPoint(x: 700, y: 400))
            #expect(dock.isOut && main.peeking == nil && dock.hitTest(NSPoint(x: 100, y: 400)) == nil)
            #expect(try await waitFor { dock.isHidden && !card.isOver })
        }

        /// A tab dragged to the window's edge brings the list, for a chat in it to take the page.
        @Test func aDraggedTabBringsTheList() async throws {
            let rig = try HalvesRig(width: 1100), main = rig.main
            defer { rig.end() }
            rig.see(.web)
            let drag = FileDrag(at: .zero, .chatGift, "salt"), list = main.sidebar.outline
            #expect(!main.left.edge.isHidden && main.left.edge.registeredDraggedTypes.contains(.chatGift))
            #expect(main.left.edge.draggingEntered(drag).isEmpty)
            #expect(try await waitFor { !main.dock.isOut })
            #expect(list.registeredDraggedTypes.contains(.chatGift))
            main.peekedAt = .distantPast   // let go elsewhere, it goes
            main.pointerMoved(to: NSPoint(x: 700, y: 400))
            #expect(main.dock.isOut)
        }

        /// The button and ⌘S have the list stay beside the page, also one the pointer brought, until they are pressed
        /// again. It stays through a look at the chats.
        @Test(arguments: [Sight.both, .web], [false, true])
        func theButtonKeepsTheList(sight: Sight, brought: Bool) async throws {
            let rig = try HalvesRig(width: 1100), main = rig.main, dock = main.dock
            defer { rig.end() }
            let wide = main.left.column.frame.width
            rig.app.sessions[0].status = .working   // the pill, which stands where the list comes, doesn't push it
            rig.see(sight)
            #expect(try await waitFor { !main.agents.isHidden })
            rig.lay()
            if brought { main.peek(main.left) }
            main.toggleSidebarPanel()
            rig.lay()
            #expect(!dock.isAside && !dock.isOut && main.left.column.frame.width == wide && main.peeking == nil)
            #expect(main.halves.edge == wide && main.sidebarShown)
            rig.see(.chats)
            rig.see(sight)
            #expect(!dock.isAside)
            main.toggleSidebarPanel()
            rig.lay()
            #expect(dock.isOut && main.halves.edge == 0 && !main.sidebarShown && !main.left.autoHide)
        }

        /// A chat picked in the list the pointer brought has the window, and the list stays where it is.
        @Test func aChatPickedInTheBroughtListLeavesItThere() throws {
            let rig = try HalvesRig(width: 1100), main = rig.main
            defer { rig.end() }
            rig.see(.web)
            main.peek(main.left)
            #expect(!main.dock.isOut)
            rig.bench.focus(session: "s2")
            rig.lay()
            #expect(rig.bench.sight == .chats && !main.dock.isAside && !main.dock.isOut && !main.dock.isHidden)
            #expect(main.peeking == nil && main.peekWatches.isEmpty)
        }

        /// The pill at the top says how many agents work, or which one asks, while the list is out of sight.
        @Test func thePillSaysHowTheAgentsAre() async throws {
            let rig = try HalvesRig(width: 1100), pill = rig.main.agents.atWork
            defer { rig.end() }
            func words() -> [String]? {
                pill.isHidden ? nil : pill.allSubviews(of: NSTextField.self).filter { !$0.isHidden }.map(\.stringValue)
            }
            /// No word of it is cut.
            func whole() -> Bool {
                rig.lay()
                return pill.allSubviews(of: NSTextField.self)
                    .allSatisfy { $0.isHidden || $0.frame.width >= $0.intrinsicContentSize.width - 1 }
            }
            func ink() -> NSColor? { pill.allSubviews(of: NSTextField.self).first?.textColor }
            rig.useAnother()
            rig.see(.web)
            await mainActorTurns()
            #expect(words() == nil)   // nothing goes on
            (rig.app.sessions[0].status, rig.app.sessions[1].status) = (.working, .working)
            #expect(try await waitFor { words() == ["2 working"] } && ink() == .labelColor)
            rig.lay()
            let toggle = rig.main.sidebarToggle.frame.maxX
            #expect(rig.main.agents.frame.minX == toggle + Metrics.gap)
            #expect(whole())
            #expect(rig.bench.place?.clear.start == rig.main.agents.frame.maxX + Metrics.gap - rig.page.minX)
            rig.app.sessions[1].status = .waiting
            #expect(try await waitFor { words() == ["Chat s2"] } && ink() == SidebarInk.asks)
            #expect(pill.accessibilityLabel() == "Chat s2 asks")
            rig.app.sessions[0].status = .error
            #expect(try await waitFor { words()?.last == "+1" })
            rig.app.sessions[0].status = .idle
            #expect(try await waitFor { words() == ["Chat s2"] })
            rig.see(.both)
            rig.lay()
            #expect(whole() && rig.main.bar.nav.frame.minX == rig.main.agents.frame.maxX + Metrics.gap)
            rig.window.setContentSize(NSSize(width: 1000, height: 900))
            #expect(whole())   // in a narrow half too
            rig.see(.web)
            #expect(whole())
            pill.clicked()
            #expect(rig.bench.sight == .chats && rig.bench.focusedTab == TabURI.session("s2"))
            #expect(words() == nil)   // the list says it
            rig.lay()
            #expect(rig.main.bar.nav.frame.minX == rig.main.sidebarToggle.frame.maxX + Metrics.iconGap)
        }

        /// What finished is counted beside those at work until it's looked at, and a click goes there.
        @Test func thePillCountsWhatIsDone() async throws {
            let rig = try HalvesRig(width: 1100), app = rig.app, pills = rig.main.agents
            defer { rig.end() }
            func words() -> [String] {
                pills.allSubviews(of: NSTextField.self).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
            }
            rig.useAnother()
            rig.see(.web)
            (app.sessions[0].status, app.sessions[1].status, app.sessions[1].unread) = (.working, .done, true)
            #expect(try await waitFor { words() == ["1 working", "1 done"] })
            rig.lay()
            #expect(pills.done.frame.minX == pills.atWork.frame.maxX + Metrics.gap)
            #expect(rig.bench.place?.clear.start == pills.frame.maxX + Metrics.gap - rig.page.minX)
            app.sessions[0].status = .idle
            #expect(try await waitFor { words() == ["1 done"] })
            rig.lay()
            #expect(pills.done.frame.minX == 0 && pills.frame.width == pills.done.frame.width)
            pills.done.clicked()
            #expect(rig.bench.focusedTab == TabURI.session("s2") && rig.bench.sight == .chats)
            app.sessions[1].unread = false   // looked at
            rig.see(.web)
            #expect(try await waitFor { pills.isHidden })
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
            for (width, list) in [(1440, 0), (1800, wide[0])] as [(CGFloat, CGFloat)] {
                rig.window.setContentSize(NSSize(width: width, height: 900))
                rig.lay()
                #expect(sides.map(\.column.frame.width) == [list, wide[1]])
            }
            #expect(rig.wall == start)
        }

        /// A name is typed in its row: the list opens for it, and closes once it has it.
        @Test func aNameIsTypedInTheOpenedList() async throws {
            let rig = try HalvesRig(width: 1100), list = rig.main.sidebar
            defer { rig.end() }
            rig.see(.both)
            #expect(try await waitFor { list.node("p:r1") != nil })
            #expect(list.startRename("r1", project: true) && !rig.main.dock.isOut)
            let cell = try #require(list.outline.view(atColumn: 0, row: 1, makeIfNecessary: false) as? SidebarCell)
            #expect(cell.title.isEditable)
            rig.main.peekedAt = .distantPast
            let away = NSPoint(x: 700, y: 400)
            rig.main.pointerMoved(to: away)
            #expect(!rig.main.dock.isOut)
            rig.window.makeFirstResponder(nil)
            #expect(try await waitFor { list.renaming == nil })
            rig.main.pointerMoved(to: away)
            #expect(rig.main.dock.isOut)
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
            #expect(rig.main.dock.isAside)
            away()
            #expect(try await waitFor(5) { rig.main.left.item.isCollapsed && !rig.main.dock.isAside })
            rig.see(.web)
            #expect(!rig.main.dock.isAside && !rig.main.sidebar.view.isHidden)   // whole, for when it slides in
            away()
            #expect(try await waitFor(5) { rig.main.dock.isAside && !rig.main.left.item.isCollapsed })
            #expect(try await waitFor(5) { rig.main.left.column.frame.width == 0 })
            #expect(try await waitFor(5) { !rig.main.isSliding })
            rig.see(.chats)
            #expect(!rig.main.dock.isAside && rig.main.left.column.frame.width == 260)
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
