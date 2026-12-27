import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// One page alone in the window, or the chats, and then everything back as it was.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageAlone {
        typealias Rig = ManyPages.Rig

        /// What stands in the window, and where.
        private func stand(_ many: Rig) -> [String] {
            many.rig.lay()
            let main = many.rig.main, columns = main.sides.map(\.column.frame.width)
            let pages = many.place.pages.inSight.compactMap(many.place.id).map(many.page)
            let note = many.place.beside.box.isHidden ? [] : ["\(many.place.beside.box.frame)"], bench = many.rig.bench
            return [
                many.words, "\(bench.sight)", "\(many.rig.wall)", "\(columns)", "\(pages)", bench.inspectorPanel
            ] + note
        }
        /// How wide a page alone in the window is: the lists are down to their icons.
        private func whole(_ many: Rig) -> CGFloat {
            many.rig.window.frame.width - InspectorController.iconColumn - 2 * Card.gap
        }

        /// The key leaves the page in front alone in the window. The same again, and everything is where it was.
        @Test func onePageAloneAndBack() throws {
            let many = try Rig("a b c d"), rig = many.rig, place = many.place
            defer { many.end() }
            place.come("b")
            let before = stand(many), bar = try #require(place.live["b"]?.placeBar)
            let alone = String(localized: "Alone in the Window"), back = String(localized: "Everything Back")
            func toggle() {
                place.run("view.maximizePane")
                rig.lay()
            }
            #expect(!bar.close.isHidden && place.name(of: "view.maximizePane") == alone)
            toggle()
            #expect(many.words == "b" && rig.bench.sight == .web && many.page("b").width == whole(many))
            #expect(bar.close.isHidden && place.name(of: "view.maximizePane") == back)
            #expect(place.view.allSubviews(of: TextButton.self).filter { !$0.isHidden }.count == 1)   // Add
            #expect(UserDefaults.standard.string(forKey: "window.sight") == "both")   // as Kelp opens again
            toggle()
            #expect(stand(many) == before && place.tabs.front == "b" && rig.bench.webHasKeys)
            #expect(!bar.close.isHidden && place.name(of: "view.maximizePane") == alone)
        }

        /// Another page of the row is alone in its turn, and those out of sight stay loaded.
        @Test func theOthersOfTheRowTakeTurns() throws {
            let many = try Rig("a b c"), place = many.place
            defer { many.end() }
            for id in ["x", "a"] { place.come(id) }
            place.run("view.maximizePane")
            let pageB = try #require(place.live["b"])
            for page in place.live.values { place.sleep(page) }
            #expect(Set(place.live.keys) == ["a", "b", "c"] && place.live["b"] === pageB)
            place.choose("c")   // by a click in the list
            #expect(many.words == "c" && many.rig.bench.isZoomed)
            place.run("view.maximizePane")
            many.rig.lay()
            #expect(many.words == "a (b) c" && place.tabs.front == "c")
        }

        /// Whatever else comes in sight, or goes, brings the rest back.
        @Test(
            arguments: [
                ("x", "x", .web), ("beside", "a x (b)", .both), ("closed", "a", .both), ("note", "a (b)", .both),
                ("a chat and back", "a b", .web), ("wall", "a b", .both)
            ] as [(String, String, Sight)])
        func anythingElseEndsIt(what: String, words: String, sight: Sight) throws {
            let many = try Rig("a b"), rig = many.rig, place = many.place, bench = rig.bench
            defer { many.end() }
            place.toggleZoom(try #require(place.live["a"]))
            #expect(many.words == "a" && bench.sight == .web)
            switch what {
            case "beside": place.putBeside("x")
            case "closed": place.tabs.close("b")
            case "note": place.show(beside: TabURI.file(Paths.notes.path + "/Whale.md"))
            case "a chat and back":
                bench.see(.chats)
                #expect(!bench.isZoomed && bench.inspectorPanel == "files")
                place.choose("a")
            case "wall":
                rig.main.left.item.isCollapsed = true   // where the list ends, its own edge is under the pointer
                rig.lay()
                let edge = rig.main.halves.grip.spot()
                try #require(rig.hand.hit(edge) === rig.main.halves.grip)   // a split view waits for a real mouse
                rig.hand.drag(edge, NSPoint(x: 700, y: edge.y))
                rig.lay()
                #expect(abs(rig.wall - 700) <= Card.gap)
            default: place.choose(what)
            }
            rig.lay()
            #expect(many.words == words && bench.sight == sight && !bench.isZoomed && !place.room.isZoomed)
        }

        /// A side column opened by hand is back too. One opened meanwhile leaves the page alone.
        @Test func theColumnsAreBackAsTheyWere() async throws {
            let many = try Rig("a b"), main = many.rig.main, place = many.place
            defer { many.end() }
            main.toggleSidebarPanel()
            let before = stand(many)
            #expect(!main.dock.isAside && main.right.folded != nil)
            place.toggleZoom(try #require(place.live["a"]))
            #expect(main.dock.isAside && main.right.folded != nil && many.words == "a")
            click(try #require(zip(main.inspector.panels, main.inspector.buttons).first { $0.0.id == "files" }?.1))
            #expect(try await waitFor { main.right.folded == nil })
            #expect(many.words == "a" && main.dock.isAside && many.rig.bench.isZoomed)
            place.run("view.maximizePane")
            #expect(stand(many) == before)
        }

        /// So does a panel opened by hand, which stays beside the pages but not beside the one alone.
        @Test func aPanelOpenedByHandIsBack() async throws {
            let many = try Rig("a b"), main = many.rig.main, place = many.place
            defer { many.end() }
            main.toggleSidebarPanel()   // the panel folds for it, and then it for the panel
            many.rig.lay()
            #expect(main.right.folded != nil)
            click(try #require(zip(main.inspector.panels, main.inspector.buttons).first { $0.0.id == "files" }?.1))
            #expect(try await waitFor { main.right.folded == nil && main.dock.isAside })
            let before = stand(many), page = try #require(place.live["a"])
            place.toggleZoom(page)
            #expect(main.right.folded != nil && many.words == "a")
            place.toggleZoom(page)
            #expect(stand(many) == before)
        }

        /// From only the pages it goes back to them, and a panel that was closed there stays closed.
        @Test func onlyThePagesAreBack() async throws {
            let many = try Rig("a b c"), bench = many.rig.bench, main = many.rig.main
            defer { many.end() }
            many.rig.see(.web)
            bench.setPanel(open: false)
            let why = "\(stand(many)) \(bench.hasIconColumn) \(main.isSliding) \(main.halves.isAside)"
            #expect(main.right.folded != nil, "\(why)")
            let before = stand(many)
            many.place.toggleZoom(try #require(many.place.live["b"]))
            #expect(many.words == "b" && bench.sight == .web)
            many.place.toggleZoom(try #require(many.place.live["b"]))
            #expect(stand(many) == before && bench.panelClosed && !bench.isZoomed)
        }

        /// With the keys in the chats the same key leaves them alone, and brings the pages back. With several panes
        /// there, it is for the panes.
        @Test func theChatsAloneAndBack() async throws {
            let many = try Rig("a b"), rig = many.rig, bench = rig.bench
            defer { many.end() }
            rig.app.sessions.removeAll { $0.id == "s2" }
            #expect(try await waitFor { rig.main.editors.current?.canZoom == false })
            func press() { rig.app.extensions.run("view.maximizePane") }
            let before = stand(many)
            #expect(!bench.webHasKeys)
            press()
            #expect(bench.sight == .chats && bench.isZoomed)
            press()
            #expect(stand(many) == before && !bench.webHasKeys && !bench.isZoomed)

            press()
            var layout = bench.layouts["a"]
            let one = layout.newGroup(beside: nil, vertical: true)
            _ = layout.newGroup(beside: one, vertical: true)
            layout.manual = true
            bench.layouts["a"] = layout
            let area = try #require(rig.main.editors.current)
            area.render()
            press()   // split meanwhile, the chats still bring the pages back first
            #expect(!area.hidesPanes && bench.sight == .both && !bench.isZoomed)
            press()
            #expect(area.hidesPanes && bench.sight == .both && !bench.isZoomed)
        }

        /// A note is out of sight meanwhile, and its page has the note's room.
        @Test func aNoteIsBackWithTheRest() throws {
            let many = try Rig("a", width: 2200), place = many.place
            defer { many.end() }
            place.show(beside: TabURI.file(Paths.notes.path + "/Whale.md"))
            many.rig.bench.showWeb()
            let before = stand(many), page = try #require(place.live["a"])
            #expect(before.count == 7)
            place.toggleZoom(page)
            many.rig.lay()
            #expect(place.beside.box.isHidden && many.page("a").width == whole(many))
            place.toggleZoom(page)
            #expect(stand(many) == before)
        }

        /// With the keys in the note beside it, a page's commands are still the page's.
        @Test func aPagesCommandsWorkFromItsNote() throws {
            let many = try Rig("a", width: 2200), place = many.place, app = many.rig.app
            defer { many.end() }
            place.show(beside: TabURI.file(Paths.notes.path + "/Whale.md"))
            many.rig.bench.showWeb()
            many.rig.lay()
            let field = NSTextView()
            place.beside.box.addSubview(field)
            many.rig.window.makeFirstResponder(field)
            #expect(place.beside.hasFocus && place.front === place.beside.panel?.content)
            #expect(app.extensions.command("browser.reload")?.enabled?() == true)
        }

        /// On screen the page goes to its new place from where it stood, and back.
        @Test func thePageTravels() async throws {
            let many = try Rig("a b"), place = many.place, page = try #require(place.live["b"])
            many.rig.window.orderFrontRegardless()
            defer { many.end() }
            /// What is left of its way: its card's, and its own in the row.
            func way() -> CGFloat {
                [place.view, page.view].reduce(0) { sum, view in
                    let slide = view.layer?.animation(forKey: "slide") as? CABasicAnimation
                    view.layer?.removeAnimation(forKey: "slide")
                    return sum + ((slide?.fromValue as? NSValue)?.sizeValue.width ?? 0)
                }
            }
            many.rig.lay()
            _ = way()
            for _ in 0..<2 {
                let was = many.page("b").minX
                await mainActorTurns()   // each click is in a turn of its own
                place.toggleZoom(page)
                many.rig.lay()
                #expect(was != many.page("b").minX && way() == was - many.page("b").minX)
            }
        }

        /// A chat's page has the window as well, and the button on its row brings the chat back beside it.
        @Test func aChatsPageAlone() async throws {
            let rig = try ChatPagesRig(), uri = TabURI.agentPage("about:blank#one", session: "s1")
            defer { rig.end() }
            try rig.opens(uri)
            try rig.press(uri)
            rig.place.run("view.maximizePane")
            rig.halves.lay()
            #expect(rig.bench.sight == .web && rig.beside == uri && rig.halves.main.dock.isAside)
            let name = String(localized: "With the Chat")
            func back() -> TextButton? {
                rig.place.view.allSubviews(of: TextButton.self).first { $0.title == name && !$0.isHidden }
            }
            #expect(try await waitFor { back() != nil })
            click(try #require(back()))
            #expect(rig.bench.sight == .both && rig.beside == uri && !rig.bench.isZoomed)
        }
    }
}
