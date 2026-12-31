import CoreGraphics
import Foundation
import Testing

/// How much slower time goes in this run: KELP_TEST_SLOW (CI's Thread Sanitizer job says 4), else 1. Every wait is
/// that much longer; what's waited for is the same.
public let testSlowness = ProcessInfo.processInfo.environment["KELP_TEST_SLOW"].flatMap(Double.init) ?? 1

/// A test's time limit, stretched by `testSlowness` as every wait is: a fixed limit beside waits that grow fails a slow
/// run whose waits all held. Whole minutes, as `TimeLimitTrait` takes them. Every `@Test`'s limit is this one.
extension Trait where Self == TimeLimitTrait {
    public static func timeLimit(minutes: Int) -> Self {
        .timeLimit(.minutes(scaled(Double(minutes))))
    }
}

/// `seconds` stretched by `testSlowness`, whole and rounded up: for a time limit inside a test's shell script (`read -t`,
/// a stand-in's `sleep`), which takes whole seconds.
public func scaled(_ seconds: Double) -> Int { Int((seconds * testSlowness).rounded(.up)) }

/// The pauses between a wait's checks: short at first (most of what's waited for lands within a few ms, and a fixed
/// 50 ms cost every wait that much), then every 50 ms.
let checkPauses = [2, 4, 8, 16, 32]

/// Whether `cond` holds within `timeout` seconds, asked ever less often up to every 50 ms (`checkPauses`): the one way
/// a test waits for something to happen.
/// A wait that runs out is an issue recorded where it waited (the caller's line), not at a later check that reads like
/// another bug; it still returns false, so a test can add what it saw (`#expect(arrived, "\(screen)")`). In the
/// caller's isolation (a main-actor test reads its views).
@discardableResult
public func waitFor(
    _ timeout: Double = 8, isolation: isolated (any Actor)? = #isolation,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ cond: () async throws -> Bool
) async throws -> Bool {
    let end = Date().addingTimeInterval(timeout * testSlowness)
    var checks = 0
    while Date() < end {
        if try await cond() { return true }
        try await Task.sleep(for: .milliseconds(checkPauses.dropFirst(checks).first ?? 50))
        checks += 1
    }
    if try await cond() { return true }
    // About forty of the app's tests wait for something to slide or fade, and fail on any branch with the lid closed.
    let asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
    let why = asleep ? " (the display is asleep: AppKit ends no slide or fade until it is on)" : ""
    Issue.record("waited \(timeout * testSlowness) s and it never held\(why)", sourceLocation: sourceLocation)
    return false
}

/// What a program wrote to `path`, once its line is whole: a shell's `>` makes the file first and fills it a moment later.
public func waitForLine(
    in path: String, _ timeout: Double = 8, isolation: isolated (any Actor)? = #isolation,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws -> String {
    var text = ""
    _ = try await waitFor(timeout, sourceLocation: sourceLocation) {
        text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        return text.hasSuffix("\n")
    }
    return text
}

/// Runs `body`, which blocks (a socket's read, a semaphore), on a thread of its own. Blocking in the test itself holds a
/// thread of the pool that every task runs on, one to a core: on CI's three, three such tests at once left none for the
/// answers they waited for, and the whole run stood still until a time limit ran out.
/// `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` (a pool of one thread) shows such a test on any Mac.
public func onOwnThread<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { done in
        Thread.detachNewThread { done.resume(with: Result(catching: body)) }
    }
}

/// `waitFor` for a test that mustn't await (the pool it would resume on is what it holds, or a blocking read is what it
/// waits on): asks `cond` on this thread as often, and records an issue at the caller's line when it runs out.
@discardableResult
public func waitBlocking(
    _ timeout: Double = 8, sourceLocation: SourceLocation = #_sourceLocation, _ cond: () throws -> Bool
) rethrows -> Bool {
    let end = Date().addingTimeInterval(timeout * testSlowness)
    var checks = 0
    while Date() < end {
        if try cond() { return true }
        usleep(useconds_t((checkPauses.dropFirst(checks).first ?? 50) * 1000))
        checks += 1
    }
    if try cond() { return true }
    Issue.record("waited \(timeout * testSlowness) s and it never held", sourceLocation: sourceLocation)
    return false
}

/// Makes a blocking `read` of `fd` give up after `seconds`, stretched by `testSlowness` as every wait is: an answer
/// that never comes fails the test instead of hanging the run, and one that comes late on a busy runner still counts.
public func readTimeout(_ fd: Int32, _ seconds: Double) {
    let scaled = seconds * testSlowness
    var limit = timeval(tv_sec: Int(scaled), tv_usec: Int32((scaled - scaled.rounded(.down)) * 1_000_000))
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
}
