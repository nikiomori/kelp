import AppKit
import TestSupport
import Testing
import os

@testable import KelpKit

/// A watch that ticks fast, over a thread that answers only when told to.
private final class Held: Sendable {
    private struct State { var asked: [@Sendable () -> Void] = [], recorded = 0 }
    private let state: OSAllocatedUnfairLock<State>, center = NotificationCenter()
    let watch: FreezeWatch
    init() {
        let state = OSAllocatedUnfairLock(initialState: State())
        self.state = state
        watch = FreezeWatch(
            every: 0.02, ask: { answer in state.withLock { $0.asked.append(answer) } },
            record: { state.withLock { $0.recorded += 1 } })
        watch.follow(center)
    }
    func comesToFront() { center.post(name: NSApplication.didBecomeActiveNotification, object: nil) }
    func goesBehind() { center.post(name: NSApplication.didResignActiveNotification, object: nil) }
    /// Answers what was asked last, and waits until it's asked again.
    func answers() async throws {
        let n = asked
        state.withLock { $0.asked.last }?()
        #expect(try await waitFor { self.asked == n + 1 })
    }
    var asked: Int { state.withLock { $0.asked.count } }
    var recorded: Int { state.withLock { $0.recorded } }
}

/// One freeze is one report however long it lasts, and the next has its own.
@Test func aFreezeIsRecordedOnce() async throws {
    let held = Held()
    held.comesToFront()
    defer { held.goesBehind() }
    #expect(try await waitFor { held.recorded == 1 })
    try await held.answers()
    #expect(try await waitFor { held.recorded == 2 })
    #expect(held.asked == 2)   // asked once a freeze, not at every tick
}

/// No clock runs while Kelp is behind other apps.
@Test func onlyKelpInFrontIsWatched() {
    let held = Held()
    #expect(!held.watch.running)
    held.comesToFront()
    #expect(held.watch.running)
    held.goesBehind()
    #expect(!held.watch.running)
}

/// A menu opened from a block of the main queue holds that queue up, and Kelp still answers.
@MainActor @Test func anOpenMenuIsNoFreeze() {
    _ = NSApplication.shared   // makes a menu's mode one of the common ones
    let answered = OSAllocatedUnfairLock(initialState: false)
    FreezeWatch.askMain { answered.withLock { $0 = true } }
    let end = Date(timeIntervalSinceNow: 5)
    while !answered.withLock({ $0 }), Date() < end { RunLoop.main.run(mode: .eventTracking, before: end) }
    #expect(answered.withLock { $0 })
}

/// The report has the stacks, and only the last few are kept. Other files in the folder stay.
@Test func aReportHasTheStacksAndOldOnesGo() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("freezes-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let old = (1...6).map { "2026-01-0\($0) 100000.txt" }
    for name in old + ["mine.md"] { try Data().write(to: folder.appendingPathComponent(name)) }
    let file = try #require(FreezeWatch.report(in: folder))
    #expect(try String(contentsOf: file, encoding: .utf8).contains("Call graph"))
    let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(left == old.suffix(FreezeWatch.kept - 1) + [file.lastPathComponent, "mine.md"])
}
