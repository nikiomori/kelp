import AppKit
import Core
import CorePhone
import Foundation
import Testing

@testable import AppTestKit
@testable import DesignKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-screen-atlas")

extension OneAtATime {
    /// Share… is offered for an agent whose conversation Kelp reads; while a link shows the chat it is Stop Sharing, and
    /// the row carries a mark at rest that says until when.
    @Test func aSharedChatHasAMarkAndStopsFromItsMenu() throws {
        func chat(_ id: String, _ agent: String) -> Session {
            Session(id: id, worktreeId: "w1", cwd: "/", command: agent, agent: agent, status: .done, title: id)
        }
        let own = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
        try withSidebar(
            repos: [atlas], worktrees: [own], sessions: [chat("one", "claude"), chat("two", "gemini")]
        ) { vc, outline in
            @MainActor func item(_ sid: String) -> [String] {
                let menu = NSMenu()
                ChatSharing.of(vc.app).addItem(to: menu, sid)
                return menu.items.map(\.title)
            }
            @MainActor func mark(_ sid: String) throws -> NSImageView {
                let cells = (0..<outline.numberOfRows).compactMap {
                    outline.view(atColumn: 0, row: $0, makeIfNecessary: true) as? SidebarCell
                }
                let found = cells.first { $0.node.kind == .agent(sid) }
                let cell = try #require(found)
                cell.update()
                return cell.sharedMark
            }
            #expect(item("one") == ["Share…"] && item("two") == [])
            try #expect(mark("one").isHidden)
            vc.app.land(SharedChatsEvent(chats: [SharedChat(session: "one", until: Date(timeIntervalSinceNow: 3600))]))
            #expect(item("one") == ["Stop Sharing"])
            let shown = try mark("one")
            #expect(!shown.isHidden && shown.toolTip?.contains("until") == true)
            try #expect(mark("two").isHidden)
            vc.app.land(SharedChatsEvent(chats: []))
            #expect(item("one") == ["Share…"])
            try #expect(mark("one").isHidden)
        }
    }

    /// The sheet starts at a day, and says who can open the link when only a tailnet reaches this Mac.
    @Test(arguments: [false, true]) func theShareSheetSaysWhoCanRead(tailnetOnly: Bool) {
        let (alert, times) = ChatSharing.question("Sync retries", tailnetOnly: tailnetOnly)
        #expect(alert.messageText == "Share “Sync retries”")
        #expect(alert.informativeText.contains("Tailscale") == tailnetOnly)
        #expect(ShareTime.allCases[times.selectedSegment] == .day)
        #expect(alert.buttons.map(\.title) == ["Copy Link", "Cancel"])
    }
}
