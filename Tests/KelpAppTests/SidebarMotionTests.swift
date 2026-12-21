import AppKit
import Core
import DesignKit
import SwiftUI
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
            let index = o.row(forItem: try #require(vc.node("a:a")) as SidebarController.Node)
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
            let index = o.row(forItem: try #require(vc.node("a:q")) as SidebarController.Node)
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

    /// With Second Line › Always, a working agent's line says its tool's step, and a new step crossfades in, at once
    /// under Reduce Motion. A step that repeats the title says "Working"; When They Need You shows no line.
    @Test func aWorkingAgentsLineSaysItsStep() throws {
        var agent = Session(
            id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working,
            title: "Fix login redirect")
        agent.step = .init(.reading, "auth.ts", files: 3)
        let always: [String: JSONValue] = ["workbench.sidebar.agentDetail": "always"]
        for reduced in [false, true] {
            Motion.pinned = reduced
            defer { Motion.pinned = nil }
            try withSidebar(
                repos: [project], worktrees: [workspace("w1", "one")], sessions: [agent], settings: always
            ) { vc, o in
                let index = o.row(forItem: try #require(vc.node("a:a")) as SidebarController.Node)
                let cell = try #require(o.view(atColumn: 0, row: index, makeIfNecessary: true) as? SidebarCell)
                #expect(cell.ask.stringValue == "Reading 3 files")
                var next = agent
                next.step = .init(.editing, "callback.ts")
                vc.app.sessions = [next]
                vc.sessionsChanged([next])
                #expect(cell.ask.stringValue == "Editing callback.ts")
                #expect((cell.ask.layer?.animationKeys()?.isEmpty == false) == !reduced)   // a CATransition's key
                next.step = .init(.editing, "Fix login redirect")
                vc.app.sessions = [next]
                vc.sessionsChanged([next])
                #expect(cell.ask.stringValue == "Working")
            }
        }
        try withSidebar(repos: [project], worktrees: [workspace("w1", "one")], sessions: [agent]) { vc, o in
            let index = o.row(forItem: try #require(vc.node("a:a")) as SidebarController.Node)
            let cell = try #require(o.view(atColumn: 0, row: index, makeIfNecessary: true) as? SidebarCell)
            #expect(cell.ask.isHidden)
        }
    }

    /// The hover card shows an agent's question up to 12 lines; anything else it says, and a question past that, stop
    /// at their limit with "…".
    @Test func theHoverCardShowsAWholeQuestion() throws {
        let question = (1...30).map { "Line \($0) of what the agent asks before its question." }.joined(separator: " ")
        @MainActor func height(_ status: AgentStatus, _ summary: String) throws -> CGFloat {
            let agent = Session(
                id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: status,
                title: "Price cache", summary: summary)
            var tall: CGFloat = 0
            try withSidebar(repos: [project], worktrees: [workspace("w1", "one")], sessions: [agent]) { vc, _ in
                let card = try #require(CardModel(.agent("a"), app: vc.app))
                tall = NSHostingView(rootView: CardView(model: card)).fittingSize.height
            }
            return tall
        }
        // What the agent says is the card's one line at size.
        let line = NSLayoutManager().defaultLineHeight(for: .ui(TextSize.heading))
        let short = try height(.waiting, "Where should the cache live?"), asked = try height(.waiting, question)
        #expect(asked - short > 10 * line && asked - short < 12 * line)   // 12 lines, not all 30
        let shortFailure = try height(.error, "Rate limit"), failed = try height(.error, question)
        #expect(failed - shortFailure > line && failed - shortFailure < 3 * line)   // 3 lines
    }
}
