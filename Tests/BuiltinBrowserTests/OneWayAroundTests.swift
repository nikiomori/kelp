import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// ⌃Tab, and ⌥⌘ with an arrow, go through the chats and the pages beside them as one row.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct OneWayAround {
        typealias Rig = ManyPages.Rig

        /// Which has the keys: the chats, by their group, or a page.
        private func keys(_ rig: HalvesRig, _ place: BrowserPlace) -> String {
            rig.lay()
            guard rig.bench.webHasKeys else { return "chats " + (rig.bench.workspaceId ?? "") }
            return place.guest == nil ? place.tabs.front ?? "" : "chat's page"
        }

        /// ⌥⌘→ goes from the chats to the first page and on through the others, opening those that are strips, and from
        /// the last round to the chats. ⌥⌘← goes the other way.
        @Test func theArrowsGoThroughChatsAndPages() throws {
            let many = try Rig("a b c"), bench = many.rig.bench
            defer { many.end() }
            func go(_ edge: NSRectEdge) -> String {
                bench.go(toward: edge)
                return keys(many.rig, many.place) + ": " + many.words
            }
            #expect(many.words == "a b (c)")
            #expect((0..<4).map { _ in go(.maxX) } == ["a: a b (c)", "b: a b (c)", "c: (a) b c", "chats a: (a) b c"])
            #expect((0..<4).map { _ in go(.minX) } == ["c: (a) b c", "b: (a) b c", "a: a b (c)", "chats a: a b (c)"])
        }

        /// Pages one above the other have ⌥⌘↑ and ⌥⌘↓. Where nothing is on that side a page has the keys for itself.
        @Test func pagesOneAboveTheOtherHaveUpAndDown() throws {
            let many = try Rig("a b/c"), bench = many.rig.bench, place = many.place
            defer { many.end() }
            func can() -> [Bool?] { ["Above", "Below", "Left", "Right"].map { bench.placeAllows("view.pane" + $0) } }
            place.come("b")
            many.rig.lay()
            #expect(can() == [true, true, true, true])
            bench.go(toward: .minY)
            #expect(keys(many.rig, place) == "c")
            bench.go(toward: .maxY)
            #expect(keys(many.rig, place) == "b")
            place.come("a")
            #expect(can() == [false, false, true, true])
            place.come("x")
            many.rig.see(.web)
            #expect(can() == [false, false, false, false])
        }

        /// ⌃Tab goes to what was used before, a page or a group of chats, and once more brings the user back.
        @Test func controlTabGoesBackAndForth() async throws {
            let many = try Rig("a b"), rig = many.rig, place = many.place, bench = rig.bench
            defer { many.end() }
            func tab() async -> String {
                rig.app.switcher.step(1)   // ⌃ isn't held, so it goes at once
                await mainActorTurns()
                return keys(rig, place)
            }
            for id in ["x", "b", "a"] { place.come(id) }
            await mainActorTurns()
            #expect(await tab() == "b" && many.words == "a b")
            #expect(await tab() == "a")
            bench.showChats()
            await mainActorTurns()
            #expect(await tab() == "a")
            #expect(await tab() == "chats a")

            rig.app.worktrees.append(Worktree(id: "w2", repoId: "r1", branch: "tide", path: "/tmp/tide"))
            bench.show(workspace: "w2")
            await mainActorTurns()
            #expect(await tab() == "chats a")
            #expect(await tab() == "chats w2")
            place.come("x")
            await mainActorTurns()
            #expect(await tab() == "chats w2")
            rig.see(.chats)
            #expect(await tab() == "x" && bench.sight == .web && many.words == "x")   // whole, as the chats were
            #expect(await tab() == "chats w2" && bench.sight == .chats)
        }

        /// Coming back to the page in front is using it, though it was in sight all along.
        @Test func thePageComeBackToWasUsedLast() async throws {
            let many = try Rig("a"), rig = many.rig, bench = rig.bench
            defer { many.end() }
            many.place.come("a")
            await mainActorTurns()
            rig.app.worktrees.append(Worktree(id: "w2", repoId: "r1", branch: "tide", path: "/tmp/tide"))
            bench.showChats()
            await mainActorTurns()
            bench.show(workspace: "w2")
            await mainActorTurns()
            bench.showWeb()
            await mainActorTurns()
            bench.showChats()
            await mainActorTurns()
            #expect(keys(rig, many.place) == "chats w2")
            rig.app.switcher.step(1)
            await mainActorTurns()
            #expect(keys(rig, many.place) == "a")
        }

        /// Without a project there are only pages, and ⌃Tab goes to the one before.
        @Test func controlTabNeedsNoProject() async throws {
            let rig = try HalvesRig(project: false), place = BrowserPlace.made(rig.app)
            defer {
                rig.see(.chats)
                rig.end()
            }
            place.restore()
            var tabs = PlaceTabs()
            tabs.pages = "ab".map {
                .init(id: .init($0), address: "about:blank#\($0)", seen: Date(timeIntervalSinceNow: -60))
            }
            tabs.front = "a"
            place.tabs = tabs
            rig.see(.web)
            rig.bench.showWeb()
            await mainActorTurns()
            rig.app.switcher.step(1)
            await mainActorTurns()
            #expect(place.tabs.front == "b")
        }

        /// A chat's page is one of them. The user's own tab that comes back as the chats go elsewhere wasn't used.
        @Test func aPageThatOnlyComesBackIsNotUsed() async throws {
            let rig = try ChatPagesRig(), uri = TabURI.agentPage("about:blank#one", session: "s1"), bench = rig.bench
            defer { rig.end() }
            func tab() async -> String {
                rig.halves.app.switcher.step(1)
                await mainActorTurns()
                return keys(rig.halves, rig.place)
            }
            try rig.opens(uri)
            try rig.press(uri)
            await mainActorTurns()
            #expect(keys(rig.halves, rig.place) == "chat's page")
            #expect(await tab() == "chats a")
            #expect(await tab() == "chat's page")
            bench.showChats()
            await mainActorTurns()
            rig.halves.app.worktrees.append(Worktree(id: "w2", repoId: "r1", branch: "tide", path: "/tmp/tide"))
            bench.show(workspace: "w2")
            #expect(try await waitFor { rig.beside == rig.own })
            #expect(await tab() == "chats a")
        }

        /// Of the pages shown now each has a row of its own, and others that stand together have one.
        @Test func pagesInSightHaveRowsOfTheirOwn() throws {
            let many = try Rig("a b"), place = many.place
            defer { many.end() }
            place.split("x", with: "y")
            for id in ["y", "b", "a"] { place.come(id) }
            #expect(place.recent.prefix(3).map(\.name) == ["Page a", "Page b", "Page x + Page y"])
            #expect(place.recent.map(\.id).prefix(3) == ["a", "b", "y"])
        }
    }
}
