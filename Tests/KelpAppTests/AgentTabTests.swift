import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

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
                if case .beside = place { asked.append(session.id) }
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

        /// What is dropped on it goes to its chat, and the page stays. A chat that asks takes nothing, nor does the
        /// page beside the tab.
        @Test(arguments: [
            (AgentStatus.idle, true, true), (.working, true, true), (.waiting, true, false), (.idle, false, false)
        ])
        func itTakesWhatIsDropped(status: AgentStatus, over: Bool, takes: Bool) async throws {
            let rig = try await Rig(status: status)
            defer { rig.halves.end() }
            var got: [String] = []
            rig.bench.takeDrop = { chat, board in
                got.append(chat + " " + (board.string(forType: .string) ?? ""))
                return true
            }
            let away = NSPoint(x: rig.tab.solidInWindow.maxX + 4, y: rig.spot.y)
            let drag = FileDrag(at: over ? rig.spot : away, .string, "low water")
            #expect(rig.tab.draggingEntered(drag) == (takes ? .copy : []) && rig.tab.isOpen == takes)
            #expect(rig.tab.performDragOperation(drag) == takes)
            #expect(got == (takes ? ["s1 low water"] : []) && !rig.tab.isOpen && rig.bench.sight == .web)
        }

        /// A paused agent's terminal has nothing to type in: it says so, and nothing is lost unsaid.
        @Test func aTerminalWithNoAgentOnItTakesNothing() async throws {
            let rig = try await Rig()
            defer { rig.halves.end() }
            let tab = try #require(rig.bench.loadedTabs("a")?.first { $0.uri == TabURI.session("s1") })
            let pane = try #require((rig.bench.content(tab, in: "a") as? SessionTab)?.pane)
            let drag = FileDrag(at: rig.spot, .string, "low water")
            pane.showChat(false)
            rig.halves.app.sessions[0].status = .paused
            pane.update(rig.halves.app.sessions[0])
            #expect(!pane.attached)
            #expect(!rig.tab.performDragOperation(drag))
            pane.showChat(true)
            #expect(rig.tab.performDragOperation(drag) && pane.chat?.model.draft.text == "low water")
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
}

/// A link is its address, a picture and a file go with the message, words go in it; also in a chat not drawn yet.
@MainActor @Test(arguments: ["words", "link", "file"]) func aDropGoesInTheMessage(what: String) throws {
    let app = AppModel(), chat = Session(id: "s1", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude")
    app.sessions = [chat]
    let pane = PaneView(session: chat, app: app), board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    pane.showChat(true)
    let model = try #require(pane.chat?.model)
    switch what {
    case "words": board.setString("low water", forType: .string)
    case "link":
        board.writeObjects([try #require(NSURL(string: "https://tide.example/curve"))])
        board.setString("The curve", forType: .string)
    default: board.writeObjects([URL(fileURLWithPath: "/tmp/kelp-shot.png") as NSURL])
    }
    #expect(pane.take(board))
    #expect(model.draft.text == ["words": "low water", "link": "https://tide.example/curve"][what] ?? "")
    #expect(model.draft.files.map { ($0 as NSString).lastPathComponent } == (what == "file" ? ["kelp-shot.png"] : []))
}
