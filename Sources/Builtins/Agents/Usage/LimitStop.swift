import Core
import Foundation
import KelpKit

extension LimitHit {
    /// When the limit resets, if that can be told. The time is read relative to when the session stopped, so "3pm"
    /// still means that day's 3pm once it has passed.
    var resetAt: Date? { resets.flatMap { ResetTime.parse($0, now: at) } }
}

/// The words for a session a plan limit stopped: the line on its row, its banner, and its title (`PlanWords`, for the
/// shell). Its strip also says who could go on with its work.
enum LimitStop {
    /// Formats a time, with its date unless the date is today.
    static func clock(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        date.formatted(date: calendar.isDate(date, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
    }

    /// When a session told to go on does, as its words say it: the limit's reset, though Kelp types a minute after it
    /// (`continueLater`), so the time is the one its button had. nil when nobody told it to.
    static func continues(_ session: Session) -> Date? {
        guard let at = session.continueAt else { return nil }
        guard let reset = session.limitHit?.resetAt, abs(at.timeIntervalSince(reset)) <= 60 else { return at }
        return reset
    }

    /// The second line of the session's row.
    static func rowLine(_ session: Session, now: Date = Date()) -> (word: String, text: String)? {
        if let at = continues(session) {   // at a limit's reset, or after an API error that passes
            return (String(localized: "Continues"), String(localized: "at \(clock(at, now: now))"))
        }
        guard let hit = session.limitHit else { return nil }
        if let at = hit.resetAt, at <= now { return (String(localized: "Limit:"), String(localized: "has reset")) }
        let resets = hit.resetAt.map { clock($0, now: now) } ?? hit.resets
        return (
            String(localized: "Limit:"), resets.map { String(localized: "resets \($0)") } ?? UsageView.label(hit.kind)
        )
    }

    /// The banner's text, such as "5 hours · resets 3:40pm".
    static func banner(_ hit: LimitHit) -> String {
        let limit = UsageView.label(hit.kind)
        return hit.resets.map { String(localized: "\(limit) · resets \($0)") } ?? limit
    }

    /// The limit in "hit its 5-hour limit", in the user's language. A model's name in it ("Opus weekly") stays.
    static func words(_ kind: String) -> String {
        let model = kind.split(separator: " ").dropLast().map { $0 + " " }.joined()
        return switch kind.dropFirst(model.count) {
        case "5-hour": model + String(localized: "5-hour (limit)", defaultValue: "5-hour", comment: place)
        case "weekly": model + String(localized: "weekly (limit)", defaultValue: "weekly", comment: place)
        case "session": model + String(localized: "session (limit)", defaultValue: "session", comment: place)
        case "usage": model + String(localized: "usage (limit)", defaultValue: "usage", comment: place)
        default: kind
        }
    }
    private static let place: StaticString = "Stands in “hit its … limit”"

    static func title(_ name: String, _ session: Session, now: Date = Date()) -> String {
        if let at = continues(session) { return String(localized: "\(name) will continue at \(clock(at, now: now))") }
        if let at = session.limitHit?.resetAt, at <= now { return String(localized: "\(name): the limit has reset") }
        return String(localized: "\(name) hit its \(words(session.limitHit?.kind ?? "")) limit")
    }
}
