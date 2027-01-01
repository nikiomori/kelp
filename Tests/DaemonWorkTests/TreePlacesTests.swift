import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// The places the tasks of every goal share on this Mac.

/// Two goals of three tasks each, the first begun earlier, and trees that start their agents only on paper.
private struct Goals {
    let d: Daemon, trees: Trees, first: String, second: String
    let mac = OSAllocatedUnfairLock<(most: Int?, isBusy: Bool)>(initialState: (4, false))

    init() throws {
        let d = try Daemon(root: tmp()), mac = mac
        let repo = try d.store.save(Repo(name: "tide", path: try makeRepo()))
        func goal(_ made: Date) throws -> String {
            var tree = TaskTree(repoId: repo.id, words: "A dial")
            for id in ["a", "b", "c"] { try tree.add(.init(id: id, title: id, words: "Draw.", done: "It shows.")) }
            try tree.allow(seen: tree.revision)
            tree.made = made
            return try d.store.save(tree).id
        }
        (first, second) = (try goal(Date() - 60), try goal(Date()))
        self.d = d
        trees = Trees(
            d.forges,
            .init(
                live: d.sessions.live,
                start: { _, _, _ in
                    try d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
                },
                ask: { _ in }, wake: { _ in }, mac: { mac.withLock { $0 } }))
    }

    /// The tasks at work once both goals were looked at, by goal.
    func atWork() async throws -> [[String]] {
        for id in [first, second] { await trees.look(id, following: d.follows) }
        return try [first, second].map { id in
            try #require(try d.store.tree(id)).tasks.filter { $0.state == .working }.map(\.id)
        }
    }
    func chat(of task: String, _ edit: (inout Session) -> Void) throws {
        let id = try #require(try d.store.tree(first)?[task]?.chat)
        var chat = try #require(try d.store.session(id))
        edit(&chat)
        try d.store.save(chat)
    }
}

/// The goals share the places, and a task whose agent waits for the user leaves its own to the next one.
@Test func theGoalsShareThePlaces() async throws {
    let goals = try Goals()
    #expect(try await goals.atWork() == [["a", "b", "c"], ["a"]])
    #expect(goals.trees.places() == [AgentPlaces(most: 4, working: 4, waiting: 2)])
    #expect(try await goals.atWork() == [["a", "b", "c"], ["a"]])
    try goals.chat(of: "a") { $0.status = .waiting }
    #expect(try await goals.atWork() == [["a", "b", "c"], ["a", "b"]])
    try goals.chat(of: "b") { $0.limitHit = LimitHit(kind: "5-hour", resets: "3pm") }
    #expect(try await goals.atWork() == [["a", "b", "c"], ["a", "b", "c"]])
}

/// A busy Mac runs one task at a time, stops none for it, and takes more again once it has rested.
@Test func aBusyMacStartsOneTask() async throws {
    let goals = try Goals()
    goals.mac.withLock { $0.isBusy = true }
    #expect(try await goals.atWork() == [["a"], []])
    #expect(goals.trees.places() == [AgentPlaces(most: 4, isBusy: true, working: 1, waiting: 5)])
    goals.mac.withLock { $0.isBusy = false }
    #expect(try await goals.atWork() == [["a", "b", "c"], ["a"]])
    goals.mac.withLock { $0.isBusy = true }
    #expect(try await goals.atWork() == [["a", "b", "c"], ["a"]])
}

/// With the switch off each task starts as soon as nothing else holds it.
@Test func withoutALimitEveryTaskStarts() async throws {
    let goals = try Goals()
    goals.mac.withLock { $0.most = nil }
    #expect(try await goals.atWork() == [["a", "b", "c"], ["a", "b", "c"]])
}

/// The goal begun first gets the places first, though the list has the newest at its top.
@Test func theEarlierGoalComesFirst() async throws {
    let goals = try Goals(), now = Date()
    goals.mac.withLock { $0.most = 3 }
    #expect(
        try await waitFor(20) {
            goals.trees.tick(now: now, following: goals.d.follows)
            return try goals.d.store.tree(goals.first)?.tasks.allSatisfy { $0.chat != nil } == true
        })
    #expect(try goals.d.store.tree(goals.second)?.tasks.allSatisfy { $0.state == .planned } == true)
}

/// The switch reaches kelpd, and a window that watches is told the places at once, not at the next reading.
@Test(.timeLimit(minutes: 1)) func theSwitchTurnsTheLimitOff() async throws {
    let r = try await world(), told = OSAllocatedUnfairLock<[AgentPlaces]>(initialState: [])
    defer { r.d.stop() }
    r.c.onNotification = { name, params in
        guard name == AgentPlacesEvent.name else { return }
        told.withLock { $0 = (try? params.decode(AgentPlacesEvent.self))?.places ?? [] }
    }
    _ = try r.d.settings.set(SettingKeys.overviewLoad.key, .bool(true))
    r.c.notify(WatchStart(.agentPlaces))
    let most = AgentPlaces.most(cores: ProcessInfo.processInfo.activeProcessorCount)
    #expect(try await waitFor { told.withLock(\.self).map(\.most) == [most] })
    _ = try await r.c.call(SettingsSet(key: SettingKeys.overviewLoad.key, value: .bool(false)))
    #expect(try await waitFor(4) { told.withLock(\.self) == [AgentPlaces(most: nil)] })   // it is read every 5 s
}
