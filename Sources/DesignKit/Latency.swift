import Foundation

/// The latency rule: a quick answer changes nothing on screen. What says "wait" (a line, a spinner, the stage) appears
/// only once the wait is long enough to notice (a second, `LoadingView.patience`). Cancel the task when the answer
/// comes. The exception is a place with nothing to show yet that asks a server: it won't answer within that second, so
/// its wait shows at once (and stays `LoadingView.held`).
@MainActor @discardableResult
public func whileSlow(_ show: @escaping @MainActor () -> Void) -> Task<Void, Never> {
    Task { @MainActor in
        guard await patienceRanOut() else { return }   // the answer came
        show()
    }
}

/// Runs `work`, calling `show` once it has taken a second (`whileSlow`). When the wait did show, it returns only once
/// the wait has stayed up `LoadingView.held`, so the answer doesn't come up under a wait that has only just appeared.
/// The caller takes the wait down with the answer.
@MainActor
public func whileSlow<T>(_ show: @escaping @MainActor () -> Void, during work: () async -> T) async -> T {
    var shown: Date?
    let wait = whileSlow {
        shown = .now
        show()
    }
    let value = await work()
    wait.cancel()
    await held(since: shown)
    return value
}

/// Sleeps out `LoadingView.patience`; false when the answer came first (the task was cancelled). On the main actor, so
/// it also sees an answer that came after the sleep ended but before the task got the main thread back: else its wait
/// came up after the answer, and the answer didn't stay under it its moment.
@MainActor
public func patienceRanOut(after wait: TimeInterval = LoadingView.patience) async -> Bool {
    do { try await Task.sleep(for: .seconds(wait)) } catch { return false }
    return !Task.isCancelled
}

/// Waits out the rest of `LoadingView.held` for a wait that came up at `shown`; at once for nil (it never showed).
public func held(since shown: Date?) async {
    guard let shown else { return }
    let left = LoadingView.held - Date.now.timeIntervalSince(shown)
    guard left > 0 else { return }
    do { try await Task.sleep(for: .seconds(left)) } catch { return }   // cancelled: its answer isn't shown
}
