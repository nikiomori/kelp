import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A web page beside the chats leaves them half of the window: of the panes that Kelp put side by side, the one in use
// shows there alone.

private let first = TabURI.session("s1"), second = TabURI.session("s2")

@MainActor private extension EditorArea {
    /// What the panes on screen show, in reading order.
    var inSight: [String] {
        (layout.root?.sessions ?? []).filter { groupViews[$0]?.window != nil }
            .compactMap { layout.groups[$0]?.selectedTab?.uri }
    }
    func pane(_ uri: String) -> String? { layout.tab(uri: uri).flatMap { layout.group(of: $0.id) } }
    func press(zoomOf uri: String) throws {
        let pane = try #require(pane(uri))
        click(try #require(groupViews[pane]?.strip.zoom))
    }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PanesBesideAPage {
        /// Two chats side by side, with the keys in the first.
        private func twoChats() throws -> (rig: HalvesRig, area: EditorArea) {
            let rig = try HalvesRig(), area = try #require(rig.main.editors.current)
            area.open(first)
            #expect(area.inSight == [first, second])
            return (rig, area)
        }
        private func end(_ rig: HalvesRig) {
            rig.see(.chats)
            rig.end()
        }
        private func file(_ name: String) throws -> String {
            let path = NSTemporaryDirectory() + "beside-\(name).txt"
            try name.write(toFile: path, atomically: true, encoding: .utf8)
            return TabURI.file(path)
        }

        /// Another chat takes the place of the one in sight once it's chosen. With the page gone, both are back as
        /// wide as they were.
        @Test func besideAPageTheChatInUseShowsAlone() throws {
            let (rig, area) = try twoChats()
            defer { end(rig) }
            let split = try #require(area.view.subviews.first as? NSSplitView)
            split.setPosition(split.frame.width / 3, ofDividerAt: 0)
            let widths = try #require(area.layout.sizes)
            rig.see(.both)
            #expect(area.inSight == [first] && !rig.bench.sideBySide)
            rig.bench.open(second)
            #expect(area.inSight == [second] && rig.bench.focusedTab == second)
            #expect(area.attendedSessions == ["s2"])
            rig.see(.web)
            rig.see(.both)
            #expect(area.inSight == [second])
            rig.see(.chats)
            #expect(area.inSight == [first, second] && rig.bench.sideBySide)
            let back = try #require(area.layout.sizes)
            #expect(back.keys == widths.keys)
            for (key, shares) in widths {   // to the point: the half may be another width now
                #expect(zip(shares, back[key] ?? []).allSatisfy { abs($0 - $1) < 0.002 }, "\(back)")
            }
        }

        /// The button at the end of its tabs and Side by Side bring all of them, also the next time a page comes.
        @Test(arguments: [true, false]) func allPanesShowOnceTheyAreAskedFor(sideBySide: Bool) throws {
            let (rig, area) = try twoChats()
            defer { end(rig) }
            rig.see(.both)
            if sideBySide { rig.bench.toggleSideBySide() } else { try area.press(zoomOf: first) }
            #expect(area.inSight == [first, second] && rig.bench.sideBySide)
            rig.see(.chats)
            rig.see(.both)
            #expect(area.inSight == [first, second])
            try area.press(zoomOf: second)
            #expect(area.inSight == [second] && !rig.bench.sideBySide)
            rig.see(.chats)
            #expect(area.inSight == [first, second])
        }

        /// An agent's command waits behind the chat, which stays where it is meanwhile. What the agent opens for the
        /// user comes in sight.
        @Test func whatAnAgentOpensForYouComesInSight() throws {
            let (rig, area) = try twoChats(), command = try file("command"), plan = try file("plan")
            defer { end(rig) }
            rig.see(.both)
            let held = area.view.constraints.map(ObjectIdentifier.init)
            area.showAside(command)
            #expect(area.inSight == [first] && area.pane(command) != nil)
            #expect(area.view.constraints.map(ObjectIdentifier.init) == held)
            rig.bench.showAside(plan)
            #expect(area.inSight == [plan])
        }

        /// The files an agent edits, followed one after another, leave the chat where it is: beside a page, and zoomed
        /// with the window to the chats.
        @Test(arguments: [true, false]) func followedFilesLeaveTheChatInSight(page: Bool) throws {
            let (rig, area) = try twoChats(), one = try file("one"), two = try file("two")
            defer { end(rig) }
            if page { rig.see(.both) } else { try area.press(zoomOf: first) }
            let held = area.view.constraints.map(ObjectIdentifier.init)
            area.showBeside(one, of: first, replacing: nil)
            area.showBeside(two, of: first, replacing: one)
            #expect(area.inSight == [first] && area.pane(two) != nil && area.pane(one) == nil)
            #expect(area.view.constraints.map(ObjectIdentifier.init) == held)
        }

        /// A chat dropped at an edge of the one in sight stands there. The third one, out of sight, becomes a tab.
        @Test func aPaneSplitBesideAPageBringsNoOther() throws {
            let (rig, area) = try twoChats()
            defer { end(rig) }
            rig.app.sessions.append(Session(id: "s3", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude"))
            area.reconcile()
            rig.see(.both)
            let pane = try #require(area.pane(first)), dropped = try #require(area.layout.tab(uri: second))
            area.groupViews[pane]?.onDropTab?(dropped.id, .minY)
            #expect(area.inSight == [first, second])
            #expect(area.pane(TabURI.session("s3")) == area.pane(first))
        }

        /// Once a chat closes, the nearest one that runs is in sight: a paused one isn't woken by that.
        @Test func aClosedChatWakesNoOther() async throws {
            let (rig, area) = try twoChats(), third = TabURI.session("s3")
            defer { end(rig) }
            var paused = Session(id: "s3", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude")
            paused.status = .paused
            rig.app.sessions.append(paused)
            rig.see(.both)
            area.layout.add(third)
            rig.bench.open(second)
            #expect(area.inSight == [second])
            area.drop(try #require(area.layout.tab(uri: second)?.id))
            #expect(area.inSight == [first] && area.layout.tab(uri: third) != nil)
        }

        /// Panes split by hand stay as the user put them, and each can still be zoomed.
        @Test func panesSplitByHandStayBesideAPage() throws {
            let (rig, area) = try twoChats()
            defer { end(rig) }
            area.arrangedByHand()
            rig.see(.both)
            #expect(area.inSight == [first, second])
            try area.press(zoomOf: second)
            #expect(area.inSight == [second])
            try area.press(zoomOf: second)
            #expect(area.inSight == [first, second])
        }

        /// A group in a window of its own has that window to itself.
        @Test func aGroupInItsOwnWindowShowsItsPanes() throws {
            let (rig, area) = try twoChats()
            defer { end(rig) }
            rig.see(.both)
            rig.bench.moveToOwnWindow("a")
            #expect(area.inSight == [first, second])
            rig.bench.returnToMain("a")
            #expect(area.inSight == [first])
        }

        /// A chat out of sight has no line under its name in the list.
        @Test func theListMarksOnlyTheChatsInSight() async throws {
            let (rig, area) = try twoChats(), list = rig.main.sidebar
            defer { end(rig) }
            #expect(try await waitFor { list.onScreen == ["s2"] })
            rig.see(.both)
            #expect(try await waitFor { list.onScreen.isEmpty })
            try area.press(zoomOf: first)
            #expect(try await waitFor { list.onScreen == ["s2"] })
        }

        /// With the window to the chats, a zoomed pane gives way to a chat chosen in another, and stays when an agent
        /// opens something.
        @Test func aZoomedPaneGivesWayToTheChatChosen() throws {
            let (rig, area) = try twoChats(), plan = try file("plan")
            defer { end(rig) }
            try area.press(zoomOf: first)
            rig.bench.open(second)
            #expect(area.inSight == [second])
            rig.bench.showAside(plan)
            #expect(area.inSight == [second] && area.pane(plan) != nil)
            try area.press(zoomOf: second)
            #expect(area.inSight == [first, second, plan])
        }
    }
}
