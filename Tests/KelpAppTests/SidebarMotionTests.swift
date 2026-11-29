import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import KelpKit

// The sidebar's rows and the line over them as they change under a still pointer, and as questions come and go.

private let project = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-screen-atlas")
private func workspace(_ id: String, _ branch: String) -> Worktree {
    Worktree(id: id, repoId: "r1", branch: branch, path: "/tmp/kelp-screen-atlas/\(id)")
}
@MainActor private func texts(_ v: NSView) -> [String] {
    let own = (v as? NSTextField).map { $0.isHidden || $0.stringValue.isEmpty ? [] : [$0.stringValue] } ?? []
    return own + v.subviews.filter { !$0.isHidden }.flatMap(texts)
}

extension OneAtATime {
    /// A row scrolled under a pointer that stays still takes over the "+" and the slot's ✕ from the row that went
    /// from under it, as its grey does, also while another window (Settings) is key.
    @Test func aRowScrolledUnderAStillPointerTakesItsControlsWithIt() throws {
        Motion.pinned = true
        defer { Motion.pinned = nil }
        let agent = Session(
            id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "One")
        try withSidebar(repos: [project], worktrees: [workspace("w1", "one")], sessions: [agent]) { vc, o in
            let window = try #require(o.window)
            let index = o.row(forItem: try #require(vc.node("a:a")))
            let row = try #require(o.rowView(atRow: index, makeIfNecessary: true) as? SidebarRowView)
            let cell = try #require(row.subviews.compactMap { $0 as? SidebarCell }.first)
            #expect(!window.isKeyWindow)
            let middle = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            for (over, hovering) in [(true, true), (false, false)] {
                let pointer = NSEvent.mouseLocation, point = over ? middle : NSPoint(x: middle.x, y: middle.y + 300)
                window.setFrameOrigin(NSPoint(x: pointer.x - point.x, y: pointer.y - point.y))
                row.recheckPointer()   // as a scroll does
                #expect(cell.hovering == hovering, "pointer over the row: \(over)")
            }
        }
    }

    /// An answered question's line fades as its row closes up, instead of going in one frame, and VoiceOver no longer
    /// hears it.
    @Test func anAnsweredQuestionsLineFadesAsTheRowCloses() async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        var ask = Session(
            id: "q", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .waiting,
            title: "Allow rm?", summary: "Needs permission")
        ask.statusAt = Date() - 60
        var held: (SidebarController, SidebarCell)?
        try withSidebar(repos: [project], worktrees: [workspace("w1", "one")], sessions: [ask]) { vc, o in
            let index = o.row(forItem: try #require(vc.node("a:q")))
            let cell = try #require(o.view(atColumn: 0, row: index, makeIfNecessary: true) as? SidebarCell)
            #expect(!cell.ask.isHidden && cell.ask.alphaValue == 1)
            var answered = ask
            answered.status = .working
            answered.summary = ""
            vc.app.sessions = [answered]
            vc.sessionsChanged([answered])
            #expect(!cell.ask.isHidden)   // still there, fading as the row closes
            #expect(cell.accessibilityLabel()?.contains("Needs permission") == false)
            held = (vc, cell)
        }
        let cell = try #require(held?.1)
        try await waitFor { cell.ask.isHidden }   // gone once faded
        #expect(cell.ask.alphaValue == 1)   // and ready to come back
    }

    /// When the Needs You capsule comes, the counts beside it slide over from where they stood instead of jumping by
    /// its width.
    @Test func theCountsSlideAsideForTheNeedsYouCapsule() throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let working = Session(
            id: "w", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Works")
        var ask = Session(
            id: "q", worktreeId: "w2", cwd: "/", command: "claude", agent: "claude", status: .waiting, title: "Ask",
            summary: "May I?")
        ask.statusAt = Date() - 60
        try withSidebar(
            repos: [project], worktrees: [workspace("w1", "one"), workspace("w2", "two")], sessions: [working]
        ) { vc, _ in
            let line = try #require(vc.view.subviews.compactMap { $0 as? AgentSummary }.first)
            line.layoutSubtreeIfNeeded()
            let row = try #require(line.subviews.first as? NSStackView)
            let count = try #require(row.arrangedSubviews.first { $0 is SummarySegment && !$0.isHidden })
            let before = count.frame.minX
            vc.app.sessions = [working, ask]
            line.update()
            #expect(texts(line).contains("1 need you"))
            #expect(count.frame.minX > before)   // beside the capsule now
            #expect(count.layer?.animation(forKey: "slide") != nil)   // and on its way there
        }
    }
}
