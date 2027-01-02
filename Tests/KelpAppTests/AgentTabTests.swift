import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The user's agent at the edge of a page that is alone in the window.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct AgentAtTheEdge {
        /// A window with the first of its two chats used last.
        @MainActor private struct Rig {
            let halves: HalvesRig
            var bench: Workbench { halves.bench }
            var tab: AgentTab { halves.main.agentTab }
            var spot: NSPoint { NSPoint(x: tab.solidInWindow.midX, y: tab.solidInWindow.midY) }

            init(_ sight: Sight = .web, status: AgentStatus = .idle) async throws {
                halves = try HalvesRig()
                let bench = halves.bench
                bench.focus(session: "s1")
                #expect(try await waitFor { bench.lastSession == "s1" })
                halves.app.sessions[0].status = status
                halves.see(sight)
                let tab = halves.main.agentTab
                #expect(try await waitFor { tab.isHidden == (bench.agentAtEdge == nil) })
            }
            /// What macOS gives a drag at that place: the view that says it takes things and stands there.
            func taker(_ at: NSPoint) -> NSView? {
                ([tab] + tab.allSubviews(of: NSView.self)).first {
                    !$0.registeredDraggedTypes.isEmpty && $0.convert($0.bounds, to: nil).contains(at)
                }
            }
            func shows(_ id: String?) async throws -> Bool {
                try await waitFor { tab.isHidden == (id == nil) && (id == nil || tab.agent?.id == id) }
            }
        }

        /// It is there while the page hides the chat, and no longer.
        @Test func itStandsAtAPageThatIsAlone() async throws {
            let rig = try await Rig(.chats), grip = rig.halves.main.halves.grip
            defer { rig.halves.end() }
            for (sight, id) in [(Sight.chats, nil), (.web, "s1"), (.both, nil), (.web, "s1")] {
                rig.halves.see(sight)
                #expect(try await rig.shows(id), "\(sight)")
            }
            #expect(abs(rig.tab.solidInWindow.midY - grip.spot().y) <= 1)
            #expect(rig.halves.hand.hit(rig.spot) === rig.tab)
            rig.halves.app.sessions[0].status = .exited
            #expect(try await rig.shows(nil))
        }

        /// A click goes to the chat, with ⌥ it comes beside the page. Pulled, it is the wall between them.
        @Test(arguments: [("click", Sight.chats), ("option", .both), ("pull", .both)] as [(String, Sight)])
        func itIsTheWayBack(how: String, sight: Sight) async throws {
            let rig = try await Rig(), hand = rig.halves.hand
            defer { rig.halves.end() }
            switch how {
            case "click": hand.click(rig.spot)
            case "option": hand.click(rig.spot, .option)
            default: hand.drag(rig.spot, NSPoint(x: 800, y: rig.spot.y))
            }
            rig.halves.lay()
            #expect(rig.bench.sight == sight)
            if how == "pull" { #expect(abs(rig.halves.wall - 800) <= AgentTab.size.width) }
            #expect(try await rig.shows(nil))
        }

        /// The chat's question shows beside it. One that can't is gone to.
        @Test(arguments: [true, false]) func aClickShowsWhatItAsks(shown: Bool) async throws {
            let rig = try await Rig(status: .waiting)
            defer { rig.halves.end() }
            var asked: [String] = []
            rig.bench.answerHere = { session, place in
                if case .clicked = place { asked.append(session.id) }
                return shown
            }
            rig.halves.hand.click(rig.spot)
            #expect(asked == ["s1"] && rig.bench.sight == (shown ? .web : .chats))
        }

        /// The card over the page answers the chat in front, which the page hides.
        @Test func theQuestionOfTheHiddenChatHasACard() async throws {
            let rig = try await Rig(status: .waiting), here = AnswerHere(rig.halves.app)
            defer { rig.halves.end() }
            defer { here.close() }
            let chat = rig.halves.app.sessions[0]
            #expect(here.open(chat, at: .beside(.zero)))
            here.close()
            rig.halves.see(.both)
            #expect(!here.open(chat, at: .beside(.zero)))   // its own pane shows it
        }

        /// A click shows its own question in the place of another chat's, which came by itself.
        @Test func aClickedQuestionTakesThePlaceOfAnother() async throws {
            let rig = try await Rig(status: .waiting), here = AnswerHere(rig.halves.app), app = rig.halves.app
            defer { rig.halves.end() }
            defer { here.close() }
            (app.sessions[0].summary, app.sessions[1].summary) = ("Which curve?", "Which size?")
            app.sessions[1].status = .waiting
            #expect(here.open(app.sessions[1], at: .beside(.zero)) && rig.bench.answering == "s2")
            #expect(here.open(app.sessions[0], at: .beside(.zero)) && rig.bench.answering == "s2")
            #expect(here.open(app.sessions[0], at: .clicked(.zero)) && rig.bench.answering == "s1")
        }

        /// Its chat's card opens on the bulge, not beside it, and the list stays in while the pointer is there.
        @Test func pointingAtItShowsItsCard() async throws {
            let rig = try await Rig(), tab = rig.tab, edge = rig.halves.main.left.edge
            defer { rig.halves.end() }
            defer { tab.card?.close() }
            #expect(tab.trackingAreas.contains { $0.options.contains(.mouseMoved) })
            let beside = NSPoint(x: tab.solidInWindow.maxX + 4, y: rig.spot.y)
            tab.mouseEntered(with: rig.halves.hand.event(.mouseMoved, beside))
            #expect((tab.card as? HoverCard)?.awaited == nil)
            tab.mouseMoved(with: rig.halves.hand.event(.mouseMoved, rig.spot))
            #expect((tab.card as? HoverCard)?.awaited == .agent("s1"))
            #expect(edge.isTaken(NSPoint(x: 1, y: rig.spot.y)) && !edge.isTaken(NSPoint(x: 1, y: 200)))
            rig.halves.main.peek(rig.halves.main.left)   // the list lies over it now
            tab.mouseMoved(with: rig.halves.hand.event(.mouseMoved, rig.spot))
            #expect((tab.card as? HoverCard)?.awaited == nil)
        }

        /// A paused chat whose tab isn't made yet isn't made for a drop: that would wake it.
        @Test func aDropDoesntWakeAPausedAgent() async throws {
            let rig = try await Rig(), board = NSPasteboard.withUniqueName()
            defer { rig.halves.end() }
            defer { board.releaseGlobally() }
            board.setString("low water", forType: .string)
            let tab = try #require(rig.bench.loadedTabs("a")?.first { $0.uri == TabURI.session("s2") })
            rig.halves.main.editors.area("a")?.contents[tab.id] = nil   // as after Kelp opened
            rig.halves.app.sessions[1].status = .paused
            #expect(rig.bench.takeDrop?("s2", board, { _ in }) == false)
            #expect(rig.bench.content(tab, in: "a", makes: false) == nil)
        }

        /// A group's own window with the keys doesn't change whose tab stands in the main one.
        @Test func anotherWindowKeepsItsAgentToItself() async throws {
            let rig = try await Rig(), app = rig.halves.app
            defer { rig.halves.end() }
            app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "side", path: "/tmp/atlas-b"))
            app.sessions.append(Session(id: "b1", worktreeId: "b", cwd: "/tmp", command: "claude", agent: "claude"))
            (rig.bench.workspaceId, rig.bench.lastSession) = ("b", "b1")   // as its window became key
            #expect(rig.bench.mainWorkspaceId == "a" && rig.bench.agentAtEdge?.id == "s1")
        }

        /// What is dropped on it goes to its chat, and the page stays. A chat that asks takes nothing, nor does the
        /// page beside the tab.
        @Test(arguments: [
            (AgentStatus.idle, true, true), (.working, true, true), (.waiting, true, false), (.idle, false, false)
        ])
        func itTakesWhatIsDropped(status: AgentStatus, over: Bool, takes: Bool) async throws {
            let rig = try await Rig(status: status)
            defer { rig.halves.end() }
            var got: [String] = []
            rig.bench.takeDrop = { chat, board, told in
                told(true)
                got.append(chat + " " + (board.string(forType: .string) ?? ""))
                return true
            }
            let away = NSPoint(x: rig.tab.solidInWindow.maxX + 4, y: rig.spot.y)
            let drag = FileDrag(at: over ? rig.spot : away, .string, "low water")
            let taker = rig.taker(drag.draggingLocation)
            #expect((taker == nil) == !over)   // beside the bulge the page is asked
            #expect((taker?.draggingEntered(drag) ?? []) == (takes ? .copy : []) && rig.tab.isOpen == takes)
            #expect((taker?.performDragOperation(drag) ?? false) == takes)
            #expect(got == (takes ? ["s1 low water"] : []) && !rig.tab.isOpen && rig.bench.sight == .web)
        }

        /// A paused agent's terminal has nothing to type in: it says so, and nothing is lost unsaid.
        @Test func aTerminalWithNoAgentOnItTakesNothing() async throws {
            let rig = try await Rig()
            defer { rig.halves.end() }
            let tab = try #require(rig.bench.loadedTabs("a")?.first { $0.uri == TabURI.session("s1") })
            let pane = try #require((rig.bench.content(tab, in: "a") as? SessionTab)?.pane)
            let drag = FileDrag(at: rig.spot, .string, "low water"), taker = try #require(rig.taker(rig.spot))
            pane.showChat(false)
            rig.halves.app.sessions[0].status = .paused
            pane.update(rig.halves.app.sessions[0])
            #expect(!pane.attached)
            #expect(!taker.performDragOperation(drag))
            pane.showChat(true)
            #expect(taker.performDragOperation(drag) && pane.chat?.model.draft.text == "low water")
        }

        /// The chat at the edge isn't counted at the top of the window too.
        @Test func thePillsCountTheOthers() async throws {
            let rig = try await Rig(status: .working), app = rig.halves.app
            defer { rig.halves.end() }
            #expect(AgentsPill.Said(app, done: false) == nil)
            app.sessions[1].status = .working
            #expect(AgentsPill.Said(app, done: false)?.next.id == "s2")
            rig.halves.see(.both)
            #expect(AgentsPill.Said(app, done: false)?.words == String(localized: "\(2) working"))
        }
    }
}

/// Its edge is one smooth line at any size: each piece goes on the way the one before it went.
@MainActor
@Test(arguments: [CGSize(width: 20, height: 68), CGSize(width: 32, height: 82), CGSize(width: 8, height: 56)])
func itsEdgeHasNoCorners(size: CGSize) {
    var at = CGPoint.zero, way: CGVector?, corners: [CGPoint] = []
    AgentTab.edge(size, middle: 0, flat: AgentTab.flat).applyWithBlock { step in
        let points = step.pointee.points, isCurve = step.pointee.type == .addCurveToPoint
        let first = points[0], end = isCurve ? points[2] : points[0], last = isCurve ? points[1] : at
        defer { at = end }
        guard step.pointee.type != .moveToPoint, hypot(end.x - at.x, end.y - at.y) > 0.01 else { return }
        func toward(_ a: CGPoint, _ b: CGPoint) -> CGVector {
            let long = hypot(b.x - a.x, b.y - a.y)
            return CGVector(dx: (b.x - a.x) / long, dy: (b.y - a.y) / long)
        }
        let starts = toward(at, first)
        if let way, way.dx * starts.dx + way.dy * starts.dy < 0.999 { corners.append(at) }
        way = toward(last, end)
    }
    #expect(corners == [] && at.y == size.height / 2)
}

/// The list doesn't slide out over the tab. Off it, with the pointer still at the edge, it does.
@MainActor @Test func theListWaitsWhileThePointerIsOnTheTab() async throws {
    let edge = EdgeTrigger(), free = EdgeTrigger()
    var came = (0, free: 0), onTab = true
    edge.onEnter = { came.0 += 1 }
    edge.isTaken = { _ in onTab }
    free.onEnter = { came.free += 1 }
    let event = try #require(
        NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
    edge.mouseEntered(with: event)
    free.mouseEntered(with: event)   // after it, so it fires after it would have
    #expect(try await waitFor { came.free == 1 } && came.0 == 0)
    onTab = false
    edge.mouseMoved(with: event)
    #expect(try await waitFor { came.0 == 1 })
    edge.mouseEntered(with: event)   // again, with no word of an exit
    #expect(try await waitFor { came.0 == 2 })
}

/// A link is its address, a picture and a file go with the message, words go in it; also in a chat not drawn yet. Many
/// words are noted as pasted ones are: the agent is told the user may not have written them.
@MainActor @Test(arguments: ["words", "many", "link", "file"]) func aDropGoesInTheMessage(what: String) throws {
    let app = AppModel(), chat = Session(id: "s1", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude")
    app.sessions = [chat]
    let pane = PaneView(session: chat, app: app), board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    pane.showChat(true)
    let model = try #require(pane.chat?.model)
    switch what {
    case "words": board.setString("low water", forType: .string)
    case "many": board.setString("1\n2\n3\n4", forType: .string)
    case "link":
        board.writeObjects([try #require(NSURL(string: "https://tide.example/curve"))])
        board.setString("The curve", forType: .string)
    default: board.writeObjects([URL(fileURLWithPath: "/tmp/kelp-shot.png") as NSURL])
    }
    #expect(pane.take(board))
    let words = ["words": "low water", "many": "1\n2\n3\n4", "link": "https://tide.example/curve"][what] ?? ""
    #expect(model.draft.text == words && model.draft.pasted == (what == "many" ? [words] : []))
    #expect(model.draft.files.map { ($0 as NSString).lastPathComponent } == (what == "file" ? ["kelp-shot.png"] : []))
}

/// A picture off a page comes with its address. For a chat on a server it is copied there, and its path on this Mac,
/// which the agent can't open, isn't in the message.
@MainActor @Test(arguments: [false, true]) func aPictureOffAPageGoesWithItsFile(onServer: Bool) throws {
    _ = testHome
    _ = NSApplication.shared   // the copy's banner: there is no daemon here
    let remote = Paths.root.appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: remote) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: remote.appendingPathComponent(RemoteHost.marker))
    let cwd = onServer ? remote.path : "/tmp", board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let app = AppModel(), chat = Session(id: "s1", worktreeId: "a", cwd: cwd, command: "claude", agent: "claude")
    app.sessions = [chat]
    let pane = PaneView(session: chat, app: app)
    pane.showChat(true)
    let picture = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { $0.fill(using: .copy) == () }
    board.setData(picture.tiffRepresentation, forType: .tiff)
    for type in [.string, .URL] as [NSPasteboard.PasteboardType] {
        board.setString("https://tide.example/c.png", forType: type)
    }
    #expect(pane.take(board))
    let draft = try #require(pane.chat?.model.draft)
    #expect(draft.files.count == (onServer ? 0 : 1) && draft.text.isEmpty)
    for file in draft.files { try FileManager.default.removeItem(atPath: file) }
}
