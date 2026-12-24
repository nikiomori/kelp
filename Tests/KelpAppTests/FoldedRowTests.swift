import AppKit
import Core
import DesignKit
import Testing

@testable import KelpKit

// A folded project's row: its name in its chats' ink, the count of the others, its git marks.
private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-screen-atlas")
private let home = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)

private func chats(_ statuses: [AgentStatus]) -> [Session] {
    statuses.enumerated().map {
        Session(
            worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: $0.element,
            title: "Chat \($0.offset)")
    }
}

/// The folded row's cell, laid out in a sidebar `width` wide.
@MainActor private func foldedRow(_ vc: SidebarController, _ o: NSOutlineView, width: CGFloat) throws -> SidebarCell {
    vc.view.frame.size.width = width
    vc.view.layoutSubtreeIfNeeded()
    let cell = try #require(o.view(atColumn: 0, row: 0, makeIfNecessary: true) as? SidebarCell)
    cell.layoutSubtreeIfNeeded()
    return cell
}

/// The words of each row, top to bottom.
@MainActor private func names(_ o: NSOutlineView) -> [[String]] {
    @MainActor func words(_ v: NSView) -> [String] {
        let own = (v as? NSTextField).flatMap { $0.isHidden || $0.stringValue.isEmpty ? nil : [$0.stringValue] } ?? []
        return own + v.subviews.filter { !$0.isHidden }.flatMap(words)
    }
    return (0..<o.numberOfRows).map { r in o.view(atColumn: 0, row: r, makeIfNecessary: true).map(words) ?? [] }
}

extension OneAtATime {
    /// The pointer on a chat whose name fills the row leaves the name whole: its chip comes only where there's room.
    @Test(arguments: [(220.0, false), (280, true)])
    func thePointerLeavesAChatsNameWhole(width: CGFloat, chipShows: Bool) throws {
        var chat = chats([.working])[0]
        chat.title = "Agent chats menu showing"
        chat.background = ["npm run dev"]
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [chat]) { vc, o in
            vc.view.frame.size.width = width
            vc.view.layoutSubtreeIfNeeded()
            let cell = try #require(o.view(atColumn: 0, row: 1, makeIfNecessary: true) as? SidebarCell)
            cell.layoutSubtreeIfNeeded()
            #expect(cell.title.stringValue == chat.title)   // whole at rest
            // What the pointer brings, without its movement, so the frames are final.
            cell.hovering = true
            cell.showChip(try #require(vc.app.session(chat.id)))
            cell.fitBadges()
            cell.layoutSubtreeIfNeeded()
            #expect(cell.title.stringValue == chat.title, "\(width) pt")
            let row = try #require(cell.chip.superview as? NSStackView)
            #expect((row.visibilityPriority(for: cell.chip) == .mustHold) == chipShows, "\(width) pt")
        }
    }

    /// A branch a chat made for itself, holding no chats, is no row of its own: the chat's row marks it, beside its
    /// name, and a click there opens the branch's changes.
    @Test func aChatsOwnBranchIsAMarkOnItsRow() throws {
        var branch = Worktree(id: "b", repoId: "r1", branch: "fix-login", path: "/tmp/kelp-screen-atlas-b")
        let chat = Session(
            id: "c", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Login")
        branch.madeBy = "c"
        try withSidebar(repos: [atlas], worktrees: [home, branch], sessions: [chat]) { vc, o in
            #expect(names(o).count == 2)   // the project and the chat: the branch has no row
            let cell = try #require(o.view(atColumn: 0, row: 1, makeIfNecessary: true) as? SidebarCell)
            vc.view.layoutSubtreeIfNeeded()
            cell.layoutSubtreeIfNeeded()
            #expect(cell.folder?.id == "b")
            #expect(cell.hasBadge.pr && cell.pr.isHidden)   // at rest the row is its name
            cell.showHoverControls(true)
            cell.layoutSubtreeIfNeeded()
            #expect(!cell.pr.isHidden)
            // Under the pointer the mark spells its branch out, and the chat's card shows that branch.
            #expect(!cell.pr.attributedTitle.string.contains("fix-login"))
            cell.spell(cell.pr, true)
            #expect(cell.pr.attributedTitle.string.contains("fix-login"))
            cell.spell(cell.pr, false)
            #expect(!cell.pr.attributedTitle.string.contains("fix-login"))
            let card = try #require(CardModel(.agent("c"), app: vc.app))
            #expect(card.branch?.id == "b" && card.folder == "b")
            // Short of room for both, the branch's mark stays and the changes dot steps aside.
            let row = try #require(cell.pr.superview as? NSStackView)
            for width in stride(from: 280, through: 120, by: -2) {
                cell.hasBadge = (true, true, false)
                vc.view.frame.size.width = CGFloat(width)
                vc.view.layoutSubtreeIfNeeded()
                cell.fitBadges()
                if row.visibilityPriority(for: cell.changes) == .mustHold {
                    #expect(row.visibilityPriority(for: cell.pr) == .mustHold, "at \(width) pt")
                }
            }
        }
        // A worktree its CLI made, no group of Kelp's, marks the row and fills the card the same way.
        var cli = chat
        cli.branchFolder = "/tmp/kelp-screen-atlas/.claude/worktrees/fix"
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [cli]) { vc, o in
            let cell = try #require(o.view(atColumn: 0, row: 1, makeIfNecessary: true) as? SidebarCell)
            #expect(cell.folder?.id == "session:c" && cell.folder?.path == cli.branchFolder)
            #expect(try #require(CardModel(.agent("c"), app: vc.app)).branch?.id == "session:c")
        }
        // A helper group the chat made, under the chat, is no second screen: the project's row keeps its screen's card.
        var helper = Worktree(id: "h", repoId: "r1", branch: "main", path: atlas.path, note: "Helpers")
        helper.madeBy = "c"
        let kid = Session(id: "k", worktreeId: "h", cwd: "/", command: "claude", agent: "claude", status: .working)
        try withSidebar(repos: [atlas], worktrees: [home, helper], sessions: [chat, kid]) { _, o in
            let project = try #require(o.item(atRow: 0) as? SidebarController.Node)
            #expect(project.cardKind == .workspace("w1"))
        }
        // With a branch holding a helper and an empty one, the row marks the empty one and the card names it too.
        var busy = Worktree(id: "b0", repoId: "r1", branch: "helpers", path: "/tmp/kelp-screen-atlas-b0")
        busy.madeBy = "c"
        let helped = Session(id: "k0", worktreeId: "b0", cwd: "/", command: "claude", agent: "claude", status: .working)
        try withSidebar(repos: [atlas], worktrees: [home, busy, branch], sessions: [chat, helped]) { vc, o in
            let cell = try #require(o.view(atColumn: 0, row: 1, makeIfNecessary: true) as? SidebarCell)
            let card = try #require(CardModel(.agent("c"), app: vc.app))
            #expect(cell.folder?.id == "b" && card.branch?.id == "b")
        }
    }

    /// A project's screens with one chat each are those chats' rows. Folded, it shows both screens', its own named by its
    /// branch, each with its name in its chats' ink, and picking one of them leaves the project folded.
    @Test func aFoldedProjectKeepsItsScreensRows() throws {
        let group = Worktree(
            id: "g", repoId: "r1", branch: "main", path: atlas.path, note: "Release",
            createdAt: Date(timeIntervalSinceNow: 60))
        let here = Session(
            worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Here")
        let there = Session(
            worktreeId: "g", cwd: "/", command: "claude", agent: "claude", status: .waiting, title: "There")
        try withSidebar(repos: [atlas], worktrees: [home, group], sessions: [here, there]) { vc, o in
            let open = names(o)
            #expect(open.count == 3)   // the project, and each screen as its only chat
            #expect(open[1].contains("Here") && open[2].contains("There"))
            // The project's card holds every screen's chats, each screen's under its name.
            let project = try #require(o.item(atRow: 0) as? SidebarController.Node)
            #expect(project.cardKind == .project("r1"))
            let card = try #require(CardModel(project.cardKind, app: vc.app))
            #expect(card.agents.map(\.id) == [here.id, there.id])
            #expect(card.heading(at: 0) != nil && card.heading(at: 1) == "Release")
            vc.toggle(try #require(o.item(atRow: 0) as? SidebarController.Node))
            let folded = names(o)
            #expect(folded.count == 3 && folded[1].contains("main") && folded[2].contains("Release"))
            // → on the folded project's row opens it again, as ← folded it; so does a screen's row's "+N" (its toggle).
            #expect(vc.outline.onRight(0) && names(o)[1].contains("Here"))
            vc.toggle(try #require(o.item(atRow: 0) as? SidebarController.Node))
            vc.toggle(try #require(o.item(atRow: 2) as? SidebarController.Node))
            #expect(names(o)[1].contains("Here"))
            vc.toggle(try #require(o.item(atRow: 0) as? SidebarController.Node))
            let screen = try #require(o.view(atColumn: 0, row: 2, makeIfNecessary: true) as? SidebarCell)
            #expect(screen.nameInk == SidebarInk.asks)   // There asks
            o.selectRowIndexes([2], byExtendingSelection: false)
            #expect(names(o).count == 3)
        }
    }

    /// A chat that has answered while its work runs turns a folded project's name blue, with a glint, unless another
    /// one works or asks.
    @Test(arguments: [(AgentStatus.idle, "answered", false), (.working, "full", true), (.waiting, "asks", false)])
    func aFoldedProjectIsBlueWhenItsChatHasAnswered(_ other: AgentStatus, ink: String, shimmers: Bool) throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        var sessions = chats([.working, other])
        sessions[0].answered = true
        sessions[0].unread = true
        try withSidebar(repos: [atlas], worktrees: [home], sessions: sessions) { vc, o in
            vc.toggle(try #require(o.item(atRow: 0) as? SidebarController.Node))
            let cell = try foldedRow(vc, o, width: 280)
            cell.title.appearance = NSAppearance(named: .darkAqua)
            cell.update()
            let inks = ["full": cell.ink(.full), "asks": SidebarInk.asks, "answered": SidebarInk.answered]
            #expect(cell.nameInk == inks[ink])
            let copy = cell.title.glintCopy
            #expect((copy != nil) == (ink == "answered") && (copy == nil || copy?.font == cell.ink.news))
            #expect((cell.title.layer?.mask != nil) == shimmers)
            #expect((cell.title.font == cell.ink.news) == (ink == "answered"))
        }
    }

    /// A folded project's name takes the ink of its most pressing chat: orange while one asks, red when one failed,
    /// the shimmer while one works (and none asks). "+N" counts the other chats with something going on.
    @Test(
        arguments: [
            ([.idle, .working, .idle, .idle, .idle], "full", true, ""),
            ([.waiting, .working, .working, .idle], "asks", false, "+2"),
            ([.working, .error], "failed", false, "+1"),
            ([.idle, .paused], "full", false, ""),
            (Array(repeating: .working, count: 12), "full", true, "+11")
        ] as [([AgentStatus], String, Bool, String)])
    func aFoldedProjectsNameSaysItsChats(_ statuses: [AgentStatus], ink: String, shimmers: Bool, more: String) throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: chats(statuses)) { vc, o in
            vc.toggle(try #require(o.item(atRow: 0) as? SidebarController.Node))
            let cell = try foldedRow(vc, o, width: 280)
            let inks = ["full": cell.ink(.full), "asks": SidebarInk.asks, "failed": SidebarInk.failed]
            #expect(cell.nameInk == inks[ink])
            #expect((cell.title.layer?.mask != nil) == shimmers)
            #expect(cell.trailing.stringValue == more && cell.trailing.isHidden == more.isEmpty)
        }
    }

    /// A narrow sidebar: the marks give way, the folded project's name stays whole (it was cut to "K…").
    @Test func aFoldedProjectsNameKeepsItsRoomFromItsMarks() throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: chats(Array(repeating: .working, count: 6))) {
            vc, o in
            vc.toggle(try #require(o.item(atRow: 0) as? SidebarController.Node))
            for width in stride(from: 120.0, through: 220, by: 10) {
                let name = try foldedRow(vc, o, width: width).title
                #expect(name.frame.width >= name.intrinsicContentSize.width - 0.5, "\(width) pt sidebar")
            }
        }
    }

    /// The pointer on the row brings its "+" and leaves the git marks as dots; on the changes dot itself, its counts.
    @Test func aGitMarkSaysItsWordsOnlyUnderThePointerOnIt() throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, o in
            let cell = try foldedRow(vc, o, width: 280)
            cell.counts = NSAttributedString(string: "+2 −1")
            cell.showHoverControls(true)
            #expect(cell.changes.attributedTitle.string == "\u{FFFC}")   // the drawn dot
            @MainActor func pointer(_ type: NSEvent.EventType) throws -> NSEvent {
                try #require(
                    NSEvent.enterExitEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                        eventNumber: 0, trackingNumber: 0, userData: nil))
            }
            cell.changes.mouseEntered(with: try pointer(.mouseEntered))
            #expect(cell.changes.attributedTitle.string == "+2 −1")
            cell.changes.mouseExited(with: try pointer(.mouseExited))
            #expect(cell.changes.attributedTitle.string == "\u{FFFC}")   // the drawn dot
        }
    }

    /// On the pointer, the counts sit in the middle of their pill, as much room on either side. They were drawn
    /// against its left end, with all the room on the right.
    @Test(arguments: [(2, 1), (49, 1161), (3600, 0)])
    func theCountsSitInTheMiddleOfTheirPill(added: Int, removed: Int) throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: []) { vc, o in
            let cell = try foldedRow(vc, o, width: 280)
            cell.counts = GitFolders.changes(added: added, removed: removed)
            cell.hasBadge.changes = true   // as for a folder with changes
            cell.showHoverControls(true)
            cell.spell(cell.changes, true)
            cell.layoutSubtreeIfNeeded()
            // The pill as tall as a row in the app (as its +): a test's row is shorter than the counts' line.
            let pill = cell.changes
            pill.frame.size.height = Metrics.iconButton
            let rep = try #require(pill.bitmapImageRepForCachingDisplay(in: pill.bounds))
            pill.cacheDisplay(in: pill.bounds, to: rep)
            // The columns with the counts' green or red in them.
            let inked = (0..<rep.pixelsWide).filter { x in
                (0..<rep.pixelsHigh).contains { y in
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else {
                        return false
                    }
                    return max(c.redComponent, c.greenComponent, c.blueComponent)
                        - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.3
                }
            }
            let first = try #require(inked.first), last = try #require(inked.last)
            let scale = CGFloat(rep.pixelsWide) / pill.bounds.width
            let left = CGFloat(first) / scale, right = CGFloat(rep.pixelsWide - 1 - last) / scale
            #expect(abs(left - right) <= 2, "\(left) pt left, \(right) pt right")
            #expect(left >= Metrics.gap - 2)
        }
    }
}
