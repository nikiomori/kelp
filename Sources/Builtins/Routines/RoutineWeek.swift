import Core
import Foundation

/// The week on the Routines tab: a column per day, and a mark per run. What ran comes from the runs, and what will run
/// comes from the schedule (`Routine.next`, the function the daemon plans with).
struct RoutineWeek {
    struct Mark: Identifiable, Equatable {
        enum Kind: Equatable { case run(Routine.Run.Outcome), next, planned }
        let id: String, at: Date, kind: Kind, run: Routine.Run?
    }
    let days: [Date]
    let now: Date
    let calendar: Calendar

    /// The week `now` is in, as the person's calendar starts it.
    init(now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
        let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func isToday(_ day: Date) -> Bool { calendar.isDate(day, inSameDayAs: now) }

    /// The routine's runs that were due on `day`, then, from now on, when it's due (the very next time is `next`).
    func marks(_ routine: Routine, runs: [Routine.Run], day: Date) -> [Mark] {
        guard let end = calendar.date(byAdding: .day, value: 1, to: day) else { return [] }
        var out = runs.filter { $0.routineId == routine.id && $0.due >= day && $0.due < end }.sorted { $0.due < $1.due }
            .map { Mark(id: $0.id, at: $0.due, kind: .run($0.outcome), run: $0) }
        guard routine.enabled, end > now else { return out }
        let next = routine.next(after: now, calendar: calendar)
        for time in routine.times(
            after: max(day.addingTimeInterval(-1), now), through: end.addingTimeInterval(-1), calendar: calendar)
        {
            out.append(
                Mark(
                    id: "\(routine.id)@\(time.timeIntervalSince1970)", at: time, kind: time == next ? .next : .planned,
                    run: nil))
        }
        return out
    }

    /// What a day's cell has room for: its quiet runs as one mark, which counts them, and beside it the runs that had
    /// something to say, then the next time due.
    struct Cell: Equatable {
        var ran: [Mark] = [], quiet: [Mark] = [], ahead: [Mark] = [], more = 0
    }

    /// Three marks fit, or two and how many more. Beside quiet runs that is one fewer, and the times after the next one
    /// aren't counted. A run that asks or failed is never among the ones left out while another could be.
    static func cell(_ marks: [Mark]) -> Cell {
        func isRun(_ mark: Mark) -> Bool { mark.run != nil }
        let quiet = marks.filter { $0.kind == .run(.quiet) }
        let shown = marks.filter { $0.kind != .run(.quiet) && (quiet.isEmpty || $0.kind != .planned) }
        let room = quiet.isEmpty ? 3 : 2
        guard shown.count > room else {
            return Cell(ran: shown.filter(isRun), quiet: quiet, ahead: shown.filter { !isRun($0) })
        }
        let pressing = shown.filter { [.run(.asked), .run(.failed)].contains($0.kind) }
        let kept = Set((pressing + shown.filter { !pressing.contains($0) }).prefix(room - 1).map(\.id))
        let fits = shown.filter { kept.contains($0.id) }
        return Cell(
            ran: fits.filter(isRun), quiet: quiet, ahead: fits.filter { !isRun($0) }, more: shown.count - fits.count)
    }

    /// "Weekdays at 9:00", "Every hour at :15", "Mondays at 10:00".
    static func schedule(_ routine: Routine, calendar: Calendar = .current) -> String {
        let at = time(routine.time)
        switch routine.every {
        case .hourly: return String(localized: "Every hour at :\(String(format: "%02d", routine.time % 60))")
        case .daily: return String(localized: "Every day at \(at)")
        case .weekdays: return String(localized: "Weekdays at \(at)")
        case .weekly:
            // English writes the day in the plural; a language that doesn't has its own form in the catalog.
            let day = calendar.weekdaySymbols[(routine.weekday - 1) % 7]
            return String(localized: "\(day)s at \(at)")
        }
    }

    /// 540 → "9:00", in the person's clock (13:30 or 1:30 PM).
    static func time(_ minutes: Int) -> String {
        RepeatFields.date(minutes).formatted(date: .omitted, time: .shortened)
    }
}
