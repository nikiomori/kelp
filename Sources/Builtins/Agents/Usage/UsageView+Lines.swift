// How the daemon's readings become the foot's lines: each limit's name, share, reset and window.
import Core
import CoreUsage
import Foundation

extension UsageView {
    /// Turns readings into lines. The daemon passes each reading with a kind ("session", "week", "week · Fable",
    /// "Gemini week"), a percent and a reset time.
    nonisolated static func lines(_ readings: [UsageGet.Limit]) -> [Line] {
        readings.map { reading in
            Line(
                label: label(reading.kind), used: reading.percent / 100,
                resets: reading.resets.map { ResetTime.shown($0) },
                resetAt: reading.resets.flatMap { ResetTime.parse($0) }, window: UsageGet.window(reading.kind),
                kind: reading.kind)
        }
    }

    nonisolated static func label(_ kind: String) -> String {
        switch kind {
        case "session", "5-hour": String(localized: "5 hours")
        case "week", "weekly": String(localized: "Week")
        case "month": String(localized: "Month")
        case "usage": String(localized: "Usage")
        case _ where kind.hasPrefix("week · "): String(localized: "Week, \(String(kind.dropFirst(7)))")
        case _ where kind.hasSuffix(" weekly"): String(localized: "Week, \(String(kind.dropLast(7)))")
        default: kind.prefix(1).uppercased() + kind.dropFirst()
        }
    }

    static func codex(_ usage: UsageGet.Result) -> [Line] {
        guard let reading = usage.codex.first else { return [] }
        let now = Date().timeIntervalSince1970
        // The window's own length names it: the free plan's only window is a month, not 5 hours.
        return [
            (reading.primaryUsedPercent, reading.primaryResetsAt, reading.primaryWindowMinutes, true),
            (reading.secondaryUsedPercent, reading.secondaryResetsAt, reading.secondaryWindowMinutes, false)
        ].compactMap { used, reset, minutes, primary in
            guard let usedPercent = used else { return nil }
            let kind = UsageGet.Codex.kind(minutes: minutes, primary: primary)
            let resetSeconds = reset ?? 0, expired = resetSeconds > 0 && resetSeconds < now
            let at = resetSeconds > now ? Date(timeIntervalSince1970: resetSeconds) : nil
            return Line(
                label: label(kind), used: expired ? 0 : usedPercent / 100, resets: at.map { ResetTime.shown($0) },
                resetAt: at,
                window: minutes.map { $0 * 60 } ?? UsageGet.window(kind), kind: kind)
        }
    }
}
