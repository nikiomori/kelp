import Core
import CoreUsage
import Foundation

/// A project's year as a calendar draws it: weeks from left to right, each from Monday down, the newest week last. A
/// day's shade says what it cost beside the other days.
@MainActor
struct ProjectYear {
    static let weeks = 53
    /// Each day on which something went on, by its week's and its weekday's place (`Place`).
    let days: [Place: UsageProject.Day]
    /// The last day drawn: today.
    let today: Place
    private let first: Date
    private let costs: [Double]

    struct Place: Hashable { var week: Int, weekday: Int }

    init(_ statistics: UsageProject.Result, now: Date = Date()) {
        let first = UsageReportView.date(statistics.since)
        let place = { (date: Date) in
            let days = Calendar.current.dateComponents([.day], from: first, to: date).day ?? 0
            return Place(week: days / 7, weekday: days % 7)
        }
        self.first = first
        days = Dictionary(
            statistics.days.map { (place(UsageReportView.date($0.day)), $0) }, uniquingKeysWith: { $1 })
        today = place(now)
        costs = statistics.days.map(\.cost).filter { $0 > 0 }.sorted()
    }

    /// Whether any day has a shade. With none the calendar says nothing and isn't drawn.
    var isEmpty: Bool { costs.isEmpty }

    /// The day's shade, 0 (nothing spent) to 4: which quarter of the days with a cost it is in, so one huge day doesn't
    /// leave the others all alike.
    func shade(_ place: Place) -> Int {
        guard let cost = days[place]?.cost, cost > 0 else { return 0 }
        let upTo = costs.lastIndex { $0 <= cost }.map { $0 + 1 } ?? 0
        return Int((Double(upTo) / Double(costs.count) * 4).rounded(.up))
    }

    func date(_ place: Place) -> Date {
        Calendar.current.date(byAdding: .day, value: place.week * 7 + place.weekday, to: first) ?? first
    }

    /// Whether `place` is a day of the calendar: none comes after today.
    func holds(_ place: Place) -> Bool {
        (0..<7).contains(place.weekday) && place.week >= 0
            && (place.week, place.weekday) <= (today.week, today.weekday)
    }

    /// The months named under the weeks, each under the week its first Monday begins. One that starts in the last two
    /// weeks has no room for its name.
    func months(from week: Int) -> [(week: Int, name: String)] {
        (week..<Self.weeks - 2).compactMap { week in
            let monday = date(Place(week: week, weekday: 0))
            guard Calendar.current.component(.day, from: monday) <= 7 else { return nil }
            return (week, monday.formatted(.dateTime.month(.abbreviated)))
        }
    }

    /// How many whole months `weeks` weeks are, for the calendar's heading.
    static func months(in weeks: Int) -> Int { max(1, Int(Double(weeks * 7) / 30.44)) }
}
