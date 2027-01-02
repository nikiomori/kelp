import AppKit
import Core
import DesignKit
import SwiftUI
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// "no news for 7m" joins the footer only while a working agent has said nothing for a while.
@MainActor @Test(arguments: [(AgentStatus.working, true, true), (.working, false, false), (.waiting, true, false)])
func theFooterSaysWhenAWorkingAgentWentQuiet(status: AgentStatus, quiet: Bool, said: Bool) {
    var agent = Session(id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: status)
    agent.quietSince = quiet ? Date().addingTimeInterval(-420) : nil
    #expect((AgentCard.quiet(agent) != nil) == said)
    if said { #expect(AgentCard.quiet(agent)?.contains("7") == true) }
}

/// Why the agent's request to the model fails is a line of its card. The card is of the moment it opened, but its state
/// is "Working" again as soon as one gets through.
@MainActor @Test func theCardSaysWhyARequestFails() throws {
    final class Said { var words = "" }
    let repo = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-card-atlas")
    let tree = Worktree(id: "w1", repoId: "r1", branch: "main", path: "/tmp/kelp-card-atlas")
    var agent = Session(id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working)
    try withSidebar(repos: [repo], worktrees: [tree], sessions: [agent]) { vc, _ in
        @MainActor func height() throws -> CGFloat {
            let card = try #require(CardModel(.agent("a"), app: vc.app))
            return NSHostingView(rootView: CardView(model: card)).fittingSize.height
        }
        let before = try height()
        agent.failing = .init(why: "Rate limited", times: 3)
        vc.app.sessions = [agent]
        #expect(try height() > before + NSLayoutManager().defaultLineHeight(for: .ui(TextSize.caption)) - 1)
        @MainActor func state(_ agent: Session) -> String {
            let said = Said()
            @MainActor func text(_ words: String) -> Text {
                said.words = words
                return Text(words)
            }
            _ = NSHostingView(rootView: StateWords(agent: agent, app: vc.app) { text($0) }).fittingSize
            return said.words
        }
        #expect(state(agent) == "Trying again")
        vc.app.sessions[0].failing = nil
        #expect(state(agent) == "Working")
    }
}

/// What filled the context opens under the footer, remembered: with it folded the card ends at the footer, opened it
/// lists every part.
@MainActor @Test func theContextOpensUnderTheFooter() throws {
    let key = "sidebar.card.contextOpen", was = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(was, forKey: key) }
    let repo = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-card-atlas")
    let tree = Worktree(id: "w1", repoId: "r1", branch: "main", path: "/tmp/kelp-card-atlas")
    let agent = Session(
        id: "a", worktreeId: "w1", cwd: "/", command: "claude", agent: "claude", status: .working, title: "Price cache",
        summary: "Reading the cache")
    let parts = SessionContextParts.Parts(
        base: 12_000,
        parts: [
            .init(kind: .files, tokens: 21_400, top: [], more: 0),
            .init(kind: .conversation, tokens: 34_700, top: [], more: 0)
        ])
    var heights: [Bool: CGFloat] = [:]
    try withSidebar(repos: [repo], worktrees: [tree], sessions: [agent]) { vc, _ in
        for open in [false, true] {
            UserDefaults.standard.set(open, forKey: key)
            let card = try #require(CardModel(.agent("a"), app: vc.app))
            card.context = .init(used: 68_100, window: 200_000)
            card.parts = parts
            heights[open] = NSHostingView(rootView: CardView(model: card)).fittingSize.height
        }
    }
    let line = NSLayoutManager().defaultLineHeight(for: .ui(TextSize.row))
    // Three rows (two parts and the base) and the room line under the bar.
    #expect(try #require(heights[true]) - #require(heights[false]) > 4 * line)
}

/// What filled the context reads as a list: each part's contents in its tooltip, this chat's parts biggest first, then
/// what every request starts with.
@MainActor @Test func contextPartsReadAsALegend() {
    #expect([640, 17_640, 31_000, 30_960, 184_200].map(shortTokens) == ["640", "17.6k", "31k", "31k", "184k"])
    typealias Parts = SessionContextParts
    let files = Parts.Part(
        kind: .files, tokens: 52_000,
        top: [.init(label: "payment.ts", tokens: 17_600), .init(label: "a.ts", tokens: 11_800, count: 2)], more: 7)
    #expect(ContextParts.detail(files) == "payment.ts 17.6k · a.ts ×2 11.8k · +7 more 22.6k")
    let talk = Parts.Part(
        kind: .conversation, tokens: 30_000,
        top: [.init(label: "replies", tokens: 25_400, count: 0), .init(label: "messages", tokens: 4_600, count: 9)],
        more: 0)
    #expect(ContextParts.detail(talk) == "Its replies 25.4k · your 9 messages 4.6k")
    let skills = Parts.Setup.Group(
        label: "Skills", tokens: 9_900,
        top: [.init(label: "transitions-dev", tokens: 520), .init(label: "review", tokens: 300)], more: 12)
    #expect(ContextParts.detail(skills) == "transitions-dev 520 · review 300 · +12 more 9.1k")
    #expect(
        ContextParts.deferred([
            .init(label: "MCP tools (deferred)", tokens: 46_800),
            .init(label: "System tools (deferred)", tokens: 13_700)
        ])
            == "Not in the context until used: MCP tools 46.8k · Built-in tools 13.7k")
    // What every request starts with, as Claude Code splits it, biggest first: three named, the rest one row; without
    // its split, one "Base". What this chat added comes first, biggest first.
    let setup = Parts.Setup(
        parts: [
            .init(label: "System prompt", tokens: 2_500), .init(label: "Skills", tokens: 9_900),
            .init(label: "Memory files", tokens: 6_100), .init(label: "Other", tokens: 11_900),
            .init(label: "System tools", tokens: 2_700)
        ], buffer: 33_000)
    let split = ContextParts(
        parts: .init(base: 33_100, parts: [files, talk], setup: setup), window: 1_000_000, compact: nil)
    #expect(split.chat.map(\.label) == ["Files read", "Conversation"])
    #expect(split.start.map(\.label) == ["Other at start", "Skills", "Memory files", "2 more"])
    #expect(split.start.last?.tokens == 5_200)
    let plain = ContextParts(parts: .init(base: 12_400, parts: [files]), window: 1_000_000, compact: nil)
    #expect(plain.start.map(\.label) == ["Base"])
    #expect(ContextParts.room(buffer: 33_000, free: 846_000) == "33k kept for compacting · 846k free")
    #expect(ContextParts.room(buffer: 0, free: 846_000) == "846k free")
}

/// Replies that wrote the context again after a break add a line and the day's strip under the parts; with none the
/// parts end at the room line as before.
@MainActor @Test(arguments: [(times: [Double](), shown: false), (times: [1, 2, 3, 4, 5], shown: true)])
func rewritesAfterBreaksShowUnderTheParts(times: [Double], shown: Bool) throws {
    _ = NSApplication.shared   // a hosting view lays out only in an app
    let now = Date()
    let stamps = times.map { now.timeIntervalSince1970 - $0 * 1800 }
    let rewrites = SessionContextParts.Rewrites(times: stamps, tokens: 912_000)
    #expect((ContextParts.rewritten(rewrites) != nil) == shown)
    if shown { #expect(ContextParts.rewritten(rewrites) == "Written again 5× today after breaks · 912k tokens") }
    let files = SessionContextParts.Part(kind: .files, tokens: 21_400, top: [], more: 0)
    func height(_ rewrites: SessionContextParts.Rewrites?) -> CGFloat {
        let parts = SessionContextParts.Parts(base: 12_000, parts: [files], rewrites: rewrites)
        return NSHostingView(rootView: ContextParts(parts: parts, window: 200_000, compact: nil, now: now))
            .fittingSize.height
    }
    #expect((height(rewrites) > height(nil) + PartsBar.height) == shown)
}

/// The strip starts on the hour of the first rewrite and ends now; each rewrite stands where its time falls.
@Test func theRewritesStripRunsFromTheFirstHourToNow() throws {
    let calendar = Calendar.current
    let now = try #require(calendar.date(bySettingHour: 15, minute: 0, second: 0, of: Date()))
    let nine = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now))
    let times = [nine.addingTimeInterval(1800), nine.addingTimeInterval(3 * 3600)].map(\.timeIntervalSince1970)
    let layout = RewriteStrip.layout(times, now: now, calendar: calendar)
    #expect(layout.from == nine)
    let at = [0.5, 3].map { $0 / 6 }   // apart: in the #expect the compiler took 2 s over it
    #expect(layout.at == at)
}
