import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private let first = TabURI.session("s1"), second = TabURI.session("s2")

@MainActor private extension EditorArea {
    /// The tabs of each pane from left to right, the one in sight with a star.
    var panes: [[String]] {
        (layout.root?.sessions ?? []).compactMap { layout.groups[$0] }.map { group in
            group.tabs.map { tab in
                let name = String(tab.uri.split(whereSeparator: { "/:".contains($0) }).last ?? "")
                return name + (tab.id == group.selectedTab?.id ? "*" : "")
            }
        }
    }
    var front: String? { layout.focusedGroup?.selectedTab?.uri }
}

extension OneAtATime {
    /// A file opened from one of two chats side by side: with little room it is a tab over the other chat, and closing
    /// it brings that back. Where three columns leave each chat enough they come.
    @MainActor @Suite(.serialized) struct NextDoor {
        private func twoChats(wide: Bool) throws -> (rig: HalvesRig, area: EditorArea) {
            let rig = try HalvesRig(), area = try #require(rig.main.editors.current)
            area.open(first)
            let room = rig.window.frame.width - area.view.bounds.width
            rig.window.setContentSize(NSSize(width: 3 * Metrics.chatColumn + (wide ? 30 : -30) + room, height: 900))
            rig.lay()
            #expect((area.view.bounds.width >= 3 * Metrics.chatColumn) == wide)
            return (rig, area)
        }
        private func file(_ name: String) throws -> String {
            let path = NSTemporaryDirectory() + name
            try name.write(toFile: path, atomically: true, encoding: .utf8)
            return TabURI.file(path)
        }

        @Test(arguments: [
            ("s2", ["s1", "a", "b*"], ["s2*"], true), ("s1", ["s1*"], ["s2", "a", "b*"], true),
            ("s2", ["s1", "a", "b*"], ["s2*"], false), ("s1", ["s1*"], ["s2", "a", "b*"], false)
        ])
        func aFileComesOverTheOtherChat(chat: String, left: [String], right: [String], tiled: Bool) async throws {
            let (rig, area) = try twoChats(wide: false), uri = TabURI.session(chat)
            defer { rig.end() }
            if !tiled { area.arrangedByHand() }
            area.open(uri)
            let panes = area.layout.root
            #expect(rig.bench.openBeside(try file("a"), in: area.workspaceId, of: chat) != nil)
            #expect(area.front == uri)   // the keys stay with the chat
            rig.bench.open(try file("b"), split: .right, rightOf: chat)
            #expect(area.panes == [left, right] && area.layout.root == panes)
            #expect(area.front?.hasSuffix("/b") == true)
            // Its place outlasts a launch, and what else opens has no pane of its own meanwhile.
            area.layout = try JSONDecoder().decode(WorkspaceLayout.self, from: JSONEncoder().encode(area.layout))
            area.arrange()
            #expect(area.panes == [left, right])
            for name in ["b", "a"] {
                let tab = try #require(area.layout.allTabs.first { $0.uri.hasSuffix("/" + name) })
                #expect(await area.closeTabAsking(tab.id))
            }
            #expect(area.panes == [["s1*"], ["s2*"]] && area.layout.root == panes && area.front == uri)
        }

        /// The files that lie over a chat go over the other one when that chat names a file: the next, or one of them.
        @Test(arguments: [("b", ["a", "b*"]), ("a", ["a*"])])
        func filesLeaveTheChatThatNamesOne(next: String, files: [String]) throws {
            let (rig, area) = try twoChats(wide: false)
            defer { rig.end() }
            area.open(second)
            rig.bench.open(try file("a"), split: .right, rightOf: "s1")
            #expect(area.panes == [["s1*"], ["s2", "a*"]])
            area.open(second)
            #expect(rig.bench.openBeside(try file(next), in: area.workspaceId, of: "s2") != nil)
            #expect(area.panes == [["s1"] + files, ["s2*"]] && area.front == second)
            area.open(first)
            rig.bench.open(try file(next), split: .right, rightOf: "s1")
            #expect(area.panes == [["s1*"], files + ["s2"]])   // in the order they stood
        }

        /// A chat left on its own is covered by no file: they have the room beside it, also the next it names. With
        /// company again they lie where they did, unless it named one meanwhile.
        @Test(arguments: [
            (false, false, ["s1", "a*"]), (false, true, ["s1", "a", "b*"]), (true, false, ["a*"]),
            (true, true, ["a", "b*"])
        ])
        func theLastChatIsNotCovered(isClosed: Bool, names: Bool, files: [String]) async throws {
            let (rig, area) = try twoChats(wide: false), app = rig.bench.app
            defer { rig.end() }
            area.open(first)
            rig.bench.open(try file("a"), split: .right, rightOf: "s1")
            #expect(area.panes == [["s1*"], ["s2", "a*"]])
            let at = try #require(app.sessions.firstIndex { $0.id == "s1" }), was = app.sessions[at].status
            if isClosed {
                #expect(await area.closeTabAsking(try #require(area.layout.tab(uri: first)).id))
            } else {
                app.sessions[at].status = .paused
                area.arrange()
            }
            if names { rig.bench.open(try file("b"), split: .right, rightOf: "s2") }
            #expect(area.panes == [["s2*"], files])
            guard !isClosed else { return }
            app.sessions[at].status = was
            area.arrange()
            let lone = Set(area.panes.filter { $0.count == 1 }.flatMap { $0 })
            #expect(lone == (names ? ["s1*", "s2*"] : ["s1*"]) && area.panes.count == (names ? 3 : 2))
        }

        @Test func aWideScreenHasThreeColumns() throws {
            let (rig, area) = try twoChats(wide: true)
            defer { rig.end() }
            _ = rig.bench.openBeside(try file("a"), in: area.workspaceId, of: "s1")
            #expect(area.panes == [["s1*"], ["s2*"], ["a*"]])
        }

        /// Files that have a pane keep to it, however narrow it is.
        @Test func aFileGoesToThePaneOfTheFiles() throws {
            let (rig, area) = try twoChats(wide: false)
            defer { rig.end() }
            area.open(try file("a"))
            #expect(area.panes == [["s1*"], ["s2*"], ["a*"]])
            _ = rig.bench.openBeside(try file("b"), in: area.workspaceId, of: "s1")
            #expect(area.panes == [["s1*"], ["s2*"], ["a", "b*"]])
        }
    }
}
