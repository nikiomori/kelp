import Foundation

/// Reads a reset time as the agents print it: "in 1h 30m", "in 3d", "3pm", "7:40am", "Oct 20 at 5am",
/// "Oct 30, 2026 3:40 PM", "November 7, 19:36". `parse` returns nil for anything else.
public enum ResetTime {
    // Made once: a literal is parsed again each time its line runs (`HeldRegex`).
    static let span = HeldRegex(/(\d+)\s*(d|h|m)\b/)
    static let clock = HeldRegex(
        #/
        (?: (jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec) [a-z]* \s+ (\d{1,2}) (?: ,\s+\d{4}\s+ | ,\s+ | \s+at\s+ | $ ) )?
        (?: (\d{1,2}) (?: :(\d{2}) )? \s* (am|pm)? )?
        /#)

    public static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        read(text, now: now, calendar: calendar)?.date
    }

    /// Writes a reset time one way, whichever agent printed it, because each CLI has its own format. Within half a day
    /// it shows the time, within the week the weekday and time, and otherwise the date and time. Text that can't be
    /// read stays as the agent wrote it.
    public static func shown(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let reading = read(text, now: now, calendar: calendar) else { return text }
        return reading.timed
            ? shown(reading.date, now: now) : reading.date.formatted(.dateTime.month(.abbreviated).day())
    }

    public static func shown(_ date: Date, now: Date = Date()) -> String {
        let left = date.timeIntervalSince(now)
        return left < 12 * 3600
            ? date.formatted(date: .omitted, time: .shortened)
            : left < 6 * 86400
                ? date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    /// `timed` is true when the text gave a time of day as well as a date.
    private static func read(_ text: String, now: Date, calendar: Calendar) -> (date: Date, timed: Bool)? {
        let lowered = text.trimmingCharacters(in: .whitespaces).lowercased()
        if lowered.hasPrefix("in ") {
            var secs = 0.0
            for match in lowered.matches(of: span.regex) {
                secs += (Double(match.1) ?? 0) * (match.2 == "d" ? 86400 : match.2 == "h" ? 3600 : 60)
            }
            return secs > 0 ? (now.addingTimeInterval(secs), true) : nil
        }
        // The text is a date, a time, or both.
        guard let match = lowered.wholeMatch(of: clock.regex), match.1 != nil || match.3 != nil else { return nil }
        var hour = 0
        if let clockHour = match.3.flatMap({ Int($0) }) {
            if match.5 == nil {   // Without am/pm ("19:36") it is a 24-hour time and needs minutes
                guard match.4 != nil, (0...23).contains(clockHour) else { return nil }
                hour = clockHour
            } else {
                guard (1...12).contains(clockHour) else { return nil }
                hour = clockHour % 12 + (match.5 == "pm" ? 12 : 0)
            }
        }
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = hour
        components.minute = match.4.flatMap { Int($0) } ?? 0
        components.second = 0
        if let mon = match.1, let day = match.2.flatMap({ Int($0) }),
            let month = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"].firstIndex(
                of: String(mon))
        {
            components.month = month + 1
            components.day = day
            guard let date = calendar.date(from: components) else { return nil }
            // Today with no time is still to come, at a time not said: its last second, so there is time left until it.
            if match.3 == nil, calendar.isDate(date, inSameDayAs: now),
                let today = calendar.dateInterval(of: .day, for: now)
            {
                return (today.end - 1, false)
            }
            return (date >= now ? date : calendar.date(byAdding: .year, value: 1, to: date)).map {
                ($0, match.3 != nil)
            }
        }
        guard let date = calendar.date(from: components) else { return nil }
        return (date >= now ? date : calendar.date(byAdding: .day, value: 1, to: date)).map { ($0, true) }
    }
}
