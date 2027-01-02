import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The sidebar's rows and the line over them as the pointer moves over them or stands still, and as questions come and
// go.

private let project = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-screen-atlas")
private func workspace(_ id: String, _ branch: String) -> Worktree {
    Worktree(id: id, repoId: "r1", branch: branch, path: "/tmp/kelp-screen-atlas/\(id)")
}
/// The pointer's move to the middle of a row.
@MainActor private func move(over row: Int, of o: NSOutlineView, at time: TimeInterval = 0) throws -> NSEvent {
    let rect = o.rect(ofRow: row)
    return try #require(
        NSEvent.mouseEvent(
            with: .mouseMoved, location: o.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), modifierFlags: [],
            timestamp: time, windowNumber: o.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 0,
            pressure: 0))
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
            let window = try #require(o.window as? PointerWindow)
            let index = o.row(forItem: try #require(vc.node("a:a")) as SidebarController.Node)
            let row = try #require(o.rowView(atRow: index, makeIfNecessary: true) as? SidebarRowView)
            let cell = try #require(row.subviews.compactMap { $0 as? SidebarCell }.first)
            #expect(!window.isKeyWindow)
            let middle = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            for (pointer, over) in [(middle, true), (NSPoint(x: middle.x, y: middle.y + 300), false)] {
                window.pointer = pointer
                row.recheckPointer()   // as a scroll does
                #expect(cell.hovering == over, "pointer over the row: \(over)")
            }
        }
    }

    /// A card or popover over the sidebar (the plan limits') is another window: the row hidden under it neither
    /// glows nor opens its card, though the pointer's moves still come to the sidebar. Nor does a row scrolled out
    /// of the list, under the foot.
    @Test func aRowUnderAnotherWindowTakesNoHover() throws {
        let many = (1...40).map { workspace("w\($0)", "feat/\($0)") }
        let cases: [(underAnother: Bool, hidden: Bool, glowing: String?)] = [
            (false, false, "p:r1"), (true, false, nil), (false, true, nil)
        ]
        for (underAnother, hidden, glowing) in cases {
            try withSidebar(repos: [project], worktrees: many, sessions: []) { vc, o in
                let own = o.window?.windowNumber ?? 0
                vc.windowUnderPointer = { underAnother ? own + 1 : own }
                // The list's own window is never shown, so its rows in view come from the scroll view's.
                let clip = try #require(o.enclosingScrollView?.contentView)
                let seen = o.convert(clip.bounds, from: clip)
                #expect(o.frame.height > seen.height)   // the list runs on under the foot
                let row = o.row(at: NSPoint(x: seen.midX, y: hidden ? seen.maxY + 12 : seen.midY))
                vc.mouseMoved(with: try move(over: row, of: o))
                #expect(vc.glowing == glowing, "under another window: \(underAnother), hidden row: \(hidden)")
                vc.card.close()
            }
        }
    }

    /// The window server is asked what's under the pointer once for a row, and again after a moment: a card may have
    /// come over a part of it.
    @Test func whatsUnderThePointerIsAskedOnceForARow() throws {
        try withSidebar(
            repos: [project], worktrees: (1...4).map { workspace("w\($0)", "feat/\($0)") }, sessions: []
        ) { vc, o in
            let own = o.window?.windowNumber ?? 0
            var asked = 0, isCovered = false
            vc.windowUnderPointer = {
                asked += 1
                return isCovered ? own + 1 : own
            }
            let moves: [(row: Int, at: TimeInterval, isCovered: Bool, asked: Int, glows: Bool)] = [
                (1, 10, false, 1, true), (1, 10.02, false, 1, true), (2, 10.04, false, 2, true),
                (2, 10.06, true, 2, true), (2, 10.2, true, 3, false), (3, 10.22, true, 4, false),
                (3, 10.4, false, 5, true)
            ]
            for step in moves {
                isCovered = step.isCovered
                vc.mouseMoved(with: try move(over: step.row, of: o, at: step.at))
                #expect(asked == step.asked && (vc.glowing != nil) == step.glows, "\(step)")
            }
            vc.card.close()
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
        let (vc, o, window) = try makeSidebar(
            repos: [project], worktrees: [workspace("w1", "one")], sessions: [ask])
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
        try await waitFor { cell.ask.isHidden }   // gone once faded
        #expect(cell.ask.alphaValue == 1)   // and ready to come back
        withExtendedLifetime(window) {}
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
