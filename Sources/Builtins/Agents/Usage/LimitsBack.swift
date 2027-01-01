import Core
import CoreUsage
import Foundation

/// Follows each limit's highest reading in its window, so that a limit that passed the alert level can be told back
/// at its reset ("Claude · Week is back"), as a level crossed was told when it filled.
/// Limit: kept by this window; a limit already high when Kelp opened counts from the first reading Kelp saw.
struct LimitsBack {
    /// A limit's highest reading in the window that ends `until`.
    struct High: Equatable {
        var agent: String, kind: String, percent: Double, requests: Int?, until: Date, window: TimeInterval?
    }
    private(set) var highs: [String: High] = [:]   // LimitForecast.key(agent, kind) → its window's highest reading

    /// Records the readings at `alertAt` or above, and returns the limits whose reset is new or has moved, to wait
    /// for. With alerts off (`alertAt` nil) it follows none.
    mutating func update(_ readings: [UsageGet.Result.Reading], alertAt: Int?, now: Date = Date()) -> [String] {
        guard let alertAt else {
            highs = [:]
            return []
        }
        var changed: [String] = []
        for reading in readings where reading.limit.percent >= Double(alertAt) {
            guard let until = reading.resetAt, until > now else { continue }
            let key = LimitForecast.key(reading.agent, reading.limit.kind)
            // A reset read from a screen ("in 4h") moves by minutes between readings: within 10 it is one window.
            if var high = highs[key], abs(high.until.timeIntervalSince(until)) < 600 {
                if reading.limit.percent > high.percent {
                    high.percent = reading.limit.percent
                    high.requests = reading.limit.requests
                    highs[key] = high
                }
                continue
            }
            highs[key] = High(
                agent: reading.agent, kind: reading.limit.kind, percent: reading.limit.percent,
                requests: reading.limit.requests, until: until, window: reading.window)
            changed.append(key)
        }
        return changed
    }

    mutating func end(_ key: String) -> High? { highs.removeValue(forKey: key) }

    /// The notification's words: "Claude · Week is back", "It reached 92%. Resets again Sat 9:00 PM." OpenRouter's
    /// day counts requests, 50 a day or 1,000 with `credits`.
    static func words(_ high: High, name: String, credits: Bool) -> (title: String, body: String) {
        let title = String(localized: "\(name) · \(UsageView.label(high.kind)) is back")
        if high.agent == UsageView.openRouterID {
            let allowed = (credits ? 1000 : 50).formatted()
            let reached = high.requests ?? Int((high.percent * (credits ? 1000 : 50) / 100).rounded())
            return (title, String(localized: "\(allowed) free requests again. It reached \(reached) of \(allowed)."))
        }
        let reached = String(localized: "It reached \(Int(high.percent.rounded()))%.")
        guard let window = high.window else { return (title, reached) }
        let next = ResetTime.shown(high.until.addingTimeInterval(window), now: high.until)
        return (title, reached + " " + String(localized: "Resets again \(next)."))
    }
}
