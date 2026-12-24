import Core
import Foundation

extension Routine {
    /// "Weekdays at 9:00", "Every hour at :15", "Mondays at 10:00".
    package func schedule(calendar: Calendar = .current) -> String {
        let at = Self.clock(time)
        switch every {
        case .hourly: return String(localized: "Every hour at :\(String(format: "%02d", time % 60))")
        case .daily: return String(localized: "Every day at \(at)")
        case .weekdays: return String(localized: "Weekdays at \(at)")
        case .weekly:
            // English writes the day in the plural; a language that doesn't has its own form in the catalog.
            let day = calendar.weekdaySymbols[(weekday - 1) % 7]
            return String(localized: "\(day)s at \(at)")
        }
    }

    /// 540 → "9:00", in the person's clock (13:30 or 1:30 PM).
    static func clock(_ minutes: Int) -> String {
        at(minutes).formatted(date: .omitted, time: .shortened)
    }

    /// Today at `minutes` after midnight.
    package static func at(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }
}

extension Session {
    /// The run of what Agents Overview comes back to by itself (`Routine.Chore.overview`) that this chat, Overview's, is
    /// at now or ended its last turn with; nil once it has answered the user since.
    @MainActor package func planned(_ app: AppModel) -> (routine: Routine, run: Routine.Run)? {
        guard role == .overview, let event = app.latest(RoutinesEvent.self) else { return nil }
        let run = event.runs.first { run in
            guard run.sessionId == id else { return false }
            guard let ended = run.ended else { return true }
            return statusAt.map { abs($0.timeIntervalSince(ended)) < 1 } ?? false
        }
        return run.flatMap { run in event.routines.first { $0.id == run.routineId }.map { ($0, run) } }
    }
}
