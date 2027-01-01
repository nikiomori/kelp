import Core
import CoreUsage
import Foundation
import os

/// The plan limits' readings over their windows (`usage.limitHistory`), so the Usage tab can draw each limit's line
/// through its window. Every `usage.get` hands its readings in (`record`); they are kept in the store, so the line
/// outlasts a restart, and each limit keeps one window of them (a day more, for the window that just reset).
final class LimitHistory: Sendable {
    static let stateKey = "usage.limitHistory"
    typealias Point = UsageLimitHistory.Point
    /// A reading this soon after the last adds nothing (readings land every ten seconds or so).
    static let spacing: TimeInterval = 120
    /// A reading that says what the last one said is kept only this long after it, so a flat stretch still has points.
    static let flat: TimeInterval = 600

    private let store: Store
    /// The readings by `UsageLimitHistory.key`, read from the store the first time they're needed.
    private let series = OSAllocatedUnfairLock<[String: [Point]]?>(initialState: nil)

    init(store: Store) { self.store = store }

    /// Adds the readings that say something new, and saves the history when one was added.
    func record(_ readings: [UsageGet.Result.Reading], now: Date = Date()) {
        series.withLock { series in
            var all = loaded(series)
            defer { series = all }
            guard Self.add(readings, to: &all, now: now) else { return }
            _ = Log.store.attempt("saving the limits' history") { try store.setDaemonState(Self.stateKey, all) }
        }
    }

    /// The history, oldest reading first in each limit.
    func all() -> [String: [Point]] {
        series.withLock { series in
            let all = loaded(series)
            series = all
            return all
        }
    }

    private func loaded(_ series: [String: [Point]]?) -> [String: [Point]] {
        series ?? store.look("the limits' history") { try $0.daemonState(Self.stateKey, as: [String: [Point]].self) }
            ?? [:]
    }

    /// Adds each reading of a limit whose window is known, unless it is no later than the last, comes within
    /// `spacing` of it, or says the same within `flat`. Points older than their window and a day are dropped, and a
    /// limit with none left goes. Returns true when the history changed.
    static func add(_ readings: [UsageGet.Result.Reading], to all: inout [String: [Point]], now: Date) -> Bool {
        var changed = false
        var windows: [String: TimeInterval] = [:]
        for reading in readings {
            guard let window = reading.window, window > 0 else { continue }
            let key = UsageLimitHistory.key(reading.agent, reading.limit.kind)
            windows[key] = window
            let at = (reading.readAt ?? reading.limit.observedAt.map { Date(timeIntervalSince1970: $0) } ?? now)
                .timeIntervalSince1970
            var points = all[key] ?? []
            if let last = points.last {
                let gap = at - last.at
                if gap < spacing || (reading.limit.percent == last.percent && gap < flat) { continue }
            }
            points.append(Point(at: at, percent: reading.limit.percent))
            all[key] = points
            changed = true
        }
        for (key, points) in all {
            // A limit not read now keeps a week's window: its own isn't known without a reading.
            let since = now.timeIntervalSince1970 - (windows[key] ?? 7 * 86400) - 86400
            let kept = points.filter { $0.at >= since }
            guard kept.count != points.count else { continue }
            all[key] = kept.isEmpty ? nil : kept
            changed = true
        }
        return changed
    }
}

extension UsageLimitHistory: Handled {
    static var quick: Bool { true }
    func handle(_ usage: AgentUsage) throws -> Result { Result(limits: usage.limitHistory.all()) }
}
