import AppKit
import Core
import DesignKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

private let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-parts-atlas")
private let home = Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path)
private func chat(_ status: AgentStatus = .idle, runs: [String] = []) -> Session {
    var chat = Session(
        id: "s1", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: status, title: "Fix login")
    chat.background = runs
    return chat
}
/// The row of the one chat.
@MainActor private func row(_ outline: NSOutlineView) throws -> SidebarCell {
    try #require(outline.view(atColumn: 0, row: 1, makeIfNecessary: true) as? SidebarCell)
}

extension OneAtATime {
    /// A row holds the parts it has shown, and the first time one shows it stands in its place, whichever came before
    /// it. The rest stay out: hidden, some thirty views of each chat's row went out of the window and into it again as
    /// the list scrolled.
    @Test func aRowHoldsThePartsItHasShown() throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [chat()]) { _, outline in
            let cell = try row(outline)
            #expect(cell.rowStack.arrangedSubviews == [cell.slot, cell.title])
            #expect(cell.rowParts.count > 10)
            for part in cell.rowParts.reversed() {
                part.isHidden = false
                cell.rowStack.place(cell.rowParts)
            }
            #expect(cell.rowStack.arrangedSubviews == cell.rowParts)
        }
    }

    /// A part the pointer brings for the first time fades in where it stands. It has no place to glide from, so with the
    /// rest of the row gliding it flew in from the corner.
    @Test func aPartThatComesFadesInWhereItStands() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [chat(.working, runs: ["npm run dev"])]) {
            _, outline in
            let cell = try row(outline)
            cell.wantsLayer = true
            #expect(cell.chip.superview == nil)
            cell.showHoverControls(true)
            #expect(!cell.chip.isHidden && cell.chip.superview === cell.rowStack)
            #expect(cell.chip.layer?.animationKeys() == ["fadeIn"])
        }
    }

    /// A chat's row has the line of its question once it asks.
    @Test func aRowHasItsQuestionsLineOnceItAsks() throws {
        try withSidebar(repos: [atlas], worktrees: [home], sessions: [chat()]) { sidebar, outline in
            let cell = try row(outline)
            #expect(cell.ask.superview == nil)
            var asking = chat(.waiting)
            asking.summary = "May I run the tests?"
            sidebar.app.sessions = [asking]
            cell.update()
            #expect(cell.ask.superview != nil && !cell.ask.isHidden)
            #expect(cell.ask.stringValue.contains("May I run the tests?"))
        }
    }
}
