import Agents
import Foundation
import Testing
import os

@testable import Core
@testable import Daemon
@testable import DaemonTestKit

// Agents Overview's agent speaks first: when it is woken, what it is told, and what it suggests.

private let fake = AgentManifest(
    id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"], resumeArgs: ["--resume"])

private struct News {
    let w: World, chat: Session?, news: OverviewNews
    /// What Kelp sees in the project, and how long nobody touched the Mac.
    let sees = OSAllocatedUnfairLock(initialState: [OverviewFact]()), idle = OSAllocatedUnfairLock(initialState: 0.0)
    let start = Date()
    var repo: String { w.repo.id }

    /// With `talked`, the user has written to the manager, which rests after its answer.
    init(talked: Bool = true) async throws {
        w = try await world(agents: [fake])
        _ = try w.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
        _ = try w.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
        chat = talked ? try await w.c.call(OverviewSend(text: "hello")) : nil
        let (sees, idle) = (sees, idle)
        news = OverviewNews(
            w.d.follows.trees, talks: { [d = w.d] in d.settings[SettingKeys.overviewTalk] != "off" },
            idle: { idle.withLock { $0 } }, look: { _ in sees.withLock { $0 } })
        if let chat {
            let live = try #require(w.d.sessions.existing(chat.id))
            #expect(try await waitFor(30) { live.state.withLock { $0.startedUp && $0.pendingPrompts.isEmpty } })
            try await rests()
        }
        let other = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "fake"))
        _ = try await w.c.call(SessionHook(id: other.id, event: "done"))   // a project in use
    }
    func rests() async throws {
        let id = try #require(chat?.id)
        _ = try await w.c.call(SessionHook(id: id, event: "working"))
        _ = try await w.c.call(SessionHook(id: id, event: "done"))
    }
    /// What the manager reads.
    func read() async throws -> String { try await w.c.call(SessionRead(id: try #require(chat?.id))) }
    func reads(_ words: String) async throws -> Bool { try await waitFor(15) { try await read().contains(words) } }
    func suggest(_ title: String, pulls: [Int]? = nil) async throws -> [OverviewIdea] {
        try await w.c.call(
            OverviewSuggest(
                repoId: repo, title: title, why: "It helps.", words: pulls == nil ? "Do it" : nil, pulls: pulls))
    }
}

/// After an hour away the manager is told once what changed and what Kelp sees. A shorter absence, one in which nothing
/// changed and a manager the user never wrote to leave it alone.
@Test func theManagerSpeaksOnceTheUserIsBack() async throws {
    let n = try await News()
    defer { n.w.d.stop() }
    n.sees.withLock {
        $0 = [
            .init(repoId: n.repo, kind: .fails, workflows: ["CI"]),
            .init(repoId: n.repo, kind: .ready, pulls: [.init(number: 12, title: "Dark icon", head: "abc")])
        ]
    }
    try n.news.change { $0.told = ["\(n.repo) fails CI"] }   // it began to fail while the user was here
    await n.news.wake(now: n.start)
    n.idle.withLock { $0 = 3000 }
    await n.news.wake(now: n.start + 3000)
    n.idle.withLock { $0 = 0 }
    await n.news.wake(now: n.start + 3100)
    #expect(try await !n.read().contains("status=\"back\""))

    await n.news.wake(now: n.start + 3100 + 4 * 3600)
    #expect(try await n.reads("The user is back after 4 h"))
    #expect(try await n.reads("Ready to merge in \(n.w.repo.name)"))
    #expect(try await n.reads("#12 Dark icon"))
    try await n.rests()
    let said = try await n.read()
    await n.news.wake(now: n.start + 3200 + 4 * 3600)
    #expect(try await n.read() == said)   // told once
}

@Test(arguments: ["nothing changed", "never written to", "off", "busy"])
func theManagerIsLeftAlone(why: String) async throws {
    let n = try await News(talked: why != "never written to")
    defer { n.w.d.stop() }
    let later = n.start + 10 * 3600
    try n.news.change { $0.seen = why == "nothing changed" ? n.start + 3600 : n.start - 3600 }
    if why == "off" { _ = try n.w.d.settings.set(SettingKeys.overviewTalk.key, .string("off")) }
    if why == "busy" { _ = try await n.w.c.call(SessionHook(id: try #require(n.chat?.id), event: "working")) }
    await n.news.wake(now: later)
    guard n.chat != nil else {
        #expect(try n.w.d.store.overviewSession() == nil)
        return
    }
    #expect(try await !n.read().contains("is back after"))
    guard why == "busy" else { return }
    try await n.rests()   // and is told once it is through
    await n.news.wake(now: later + 60)
    #expect(try await n.reads("is back after"))
}

/// Tests that begin to fail while the user is here are told at once, and only once.
@Test func whatBreaksIsToldOnce() async throws {
    let n = try await News()
    defer { n.w.d.stop() }
    await n.news.wake(now: n.start)
    n.sees.withLock { $0 = [.init(repoId: n.repo, kind: .fails, workflows: ["CI"])] }
    await n.news.wake(now: n.start + 300)   // the projects are looked at every ten minutes
    #expect(try await !n.read().contains("status=\"news\""))
    await n.news.wake(now: n.start + 700)
    #expect(try await n.reads("CI fails on main of \(n.w.repo.name)"))
    #expect(n.news.kept.told == ["\(n.repo) fails CI"])
}

/// At most three suggestions wait. The one the user starts is a goal in their words, and the one they leave isn't made
/// again.
@Test func aSuggestionWaitsForTheUser() async throws {
    let n = try await News()
    defer { n.w.d.stop() }
    _ = try await n.suggest("Fix the tests")
    _ = try await n.suggest("Fix  the Tests")   // the same one again
    _ = try await n.suggest("Write the notes")
    let all = try await n.suggest("Tidy the icons")
    #expect(all.map(\.title) == ["Fix the Tests", "Write the notes", "Tidy the icons"])
    await #expect(throws: RPCError.self) { _ = try await n.suggest("One more") }
    await #expect(throws: RPCError.self) { _ = try await n.suggest("Merge it", pulls: [7]) }   // not ready

    _ = try await n.w.c.call(OverviewSettle(id: all[1].id, yes: false))
    await #expect(throws: RPCError.self) { _ = try await n.suggest("Write the notes") }
    _ = try await n.w.c.call(OverviewSettle(id: all[0].id, yes: true))
    #expect(try n.w.d.store.trees().map(\.words) == ["Fix the Tests\nDo it"])
    #expect(try n.w.d.store.trees().first?.state == .draft)   // its tasks are theirs to look at first
    #expect(try await n.w.c.call(OverviewIdeas()).map(\.title) == ["Tidy the icons"])
    _ = try await n.w.c.call(OverviewFacts())   // without GitHub it answers as well
}

/// A goal's own pull requests go in by themselves, as does a joint one with those it took: none of them is a fact.
@Test func whatGoesInByItselfIsNoFact() async throws {
    let n = try await News()
    defer { n.w.d.stop() }
    var tree = TaskTree(repoId: n.repo, words: "A dial")
    var task = TreeTask(id: "dial", title: "Dial", words: "Draw it.", done: "A dial.", needs: [], agent: nil)
    (task.state, task.number) = (.ready, 12)
    tree.tasks = [task]
    try n.w.d.store.save(tree)
    let taken = JointMerge.Part(number: 14, title: "P", branch: "p")
    try n.w.d.store.save(
        JointMerge(repoId: n.repo, number: 15, head: "h", taken: [taken], leftOut: [], checks: []))
    n.sees.withLock {
        $0 = [.init(repoId: n.repo, kind: .ready, pulls: (12...15).map { .init(number: $0, title: "P", head: "h") })]
    }
    #expect(await n.news.facts().flatMap(\.pulls).map(\.number) == [13])
}
