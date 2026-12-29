import Core
import Foundation

/// What the History chart's bars are split by, and the table under it lists: one switch for both.
enum UsageSplit: Int, CaseIterable {
    case agent, model, project, chat

    /// One row of the table under the split: an agent (by id), a model, a project or a chat (by `Chat.id`).
    struct Row: Equatable {
        var id: String, cost: Double, tokens: Int
    }
    /// One bar's part: what `key` (a coloured row's id, or `other`) used in one day or month.
    struct Bar: Hashable {
        var date: Date, key: String, value: Double
    }
    /// The key the rows without a colour of their own share in the chart.
    static let other = "\u{1F}other"

    /// The rows that get a colour of their own, the biggest first: of the `rows` the table lists, each with at least
    /// 1 % of the span's `total`, at most `slots` of them. The rest stack as one grey part, so every colour in the
    /// chart has its row in sight.
    static func coloured(_ rows: [Row], total: Double, byCost: Bool, slots: Int) -> [String] {
        let value = { (row: Row) in byCost ? row.cost : Double(row.tokens) }
        guard total > 0 else { return [] }
        return rows.filter { value($0) / total >= 0.01 }.sorted { value($0) > value($1) }.prefix(slots).map(\.id)
    }

    /// The parts with what the days' `totals` hold beyond them as `other`'s: the chats split only the chats the
    /// daemon lists, and the bars still add up to each day.
    static func withRest(
        _ parts: [(day: String, name: String, cost: Double, tokens: Int)],
        totals: [(day: String, cost: Double, tokens: Int)]
    ) -> [(day: String, name: String, cost: Double, tokens: Int)] {
        var rest: [String: (cost: Double, tokens: Int)] = [:]
        for total in totals {
            rest[total.day, default: (0, 0)].cost += total.cost
            rest[total.day]?.tokens += total.tokens
        }
        for part in parts {
            rest[part.day]?.cost -= part.cost
            rest[part.day]?.tokens -= part.tokens
        }
        // Limit: a cent left over from summing in another order isn't drawn.
        let left = rest.filter { $0.value.cost > 0.01 || $0.value.tokens > 0 }.sorted { $0.key < $1.key }
        return parts + left.map { ($0.key, other, max(0, $0.value.cost), max(0, $0.value.tokens)) }
    }

    /// The date of the bar that `time` falls in: the start of its day, or of its month.
    static func bar(at time: Date, months: Bool, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: months ? .month : .day, for: time)?.start ?? time
    }

    /// Sums the parts (day, name, cost, tokens) into bars by day, or by month, keyed by a coloured name or `other`.
    static func bars(
        _ parts: [(day: String, name: String, cost: Double, tokens: Int)], coloured: Set<String>, byCost: Bool,
        months: Bool, date: (String) -> Date, calendar: Calendar = .current
    ) -> [Bar] {
        var sums: [Bar: Double] = [:]
        var dates: [String: Date] = [:]   // each day is read once: a year's thousands of parts share its days
        for part in parts {
            let at = dates[part.day] ?? bar(at: date(part.day), months: months, calendar: calendar)
            dates[part.day] = at
            let key = coloured.contains(part.name) ? part.name : other
            sums[Bar(date: at, key: key, value: 0), default: 0] += byCost ? part.cost : Double(part.tokens)
        }
        return sums.filter { $0.value > 0 }.map { Bar(date: $0.key.date, key: $0.key.key, value: $0.value) }
            .sorted { ($0.date, $0.key) < ($1.date, $1.key) }
    }

    /// Where a plan week begins within `span`: every seven days from `weekStart`, before it and after.
    static func weekMarks(_ weekStart: Date, in span: ClosedRange<Date>) -> [Date] {
        let week: TimeInterval = 7 * 86400
        let first = weekStart.addingTimeInterval(
            (span.lowerBound.timeIntervalSince(weekStart) / week).rounded(.up) * week)
        return Array(
            stride(from: first.timeIntervalSince1970, through: span.upperBound.timeIntervalSince1970, by: week)
        )
        .map { Date(timeIntervalSince1970: $0) }
    }

    /// "73.0%", "<0.1%": a row's share, with one decimal so a row at 99.8 % still shows the rest come to something.
    static func share(_ part: Double, of total: Double) -> String {
        guard total > 0 else { return "0%" }
        let share = part / total
        return share > 0 && share < 0.001 ? "<0.1%" : share.formatted(.percent.precision(.fractionLength(1)))
    }
}
