import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinRoutines

/// Berlin's calendar, weeks from Monday, and a reader of "yyyy-MM-dd HH:mm" in it.
private func berlin() throws -> (Calendar, (String) throws -> Date) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
    cal.locale = Locale(identifier: "en_US")
    cal.firstWeekday = 2
    let f = DateFormatter()
    f.calendar = cal
    f.timeZone = cal.timeZone
    f.dateFormat = "yyyy-MM-dd HH:mm"
    return (cal, { s in try #require(f.date(from: s)) })
}

/// The Routines tab's week: a day's runs as they went, and from now on when it's due — the next one marked.
@Test func aRoutinesWeekShowsRunsThenWhatsDue() throws {
    let (cal, at) = try berlin()
    let week = RoutineWeek(now: try at("2026-10-29 11:14"), calendar: cal)
    let monday = try at("2026-10-26 00:00")
    #expect(week.days.count == 7 && week.days.first == monday)
    let r = Routine(
        id: "r", name: "Morning triage", repoId: "p", agent: "claude", prompt: "x", every: .weekdays, time: 9 * 60)
    let wed = Routine.Run(
        routineId: "r", due: try at("2026-10-28 09:00"), outcome: .failed, summary: "gh is not signed in")
    #expect(week.marks(r, runs: [wed], day: week.days[2]).map(\.kind) == [.run(.failed)])
    #expect(week.marks(r, runs: [wed], day: week.days[3]).isEmpty)   // today's 9:00 has gone by without a run
    #expect(week.marks(r, runs: [], day: week.days[4]).map(\.kind) == [.next])
    #expect(week.marks(r, runs: [], day: week.days[5]).isEmpty)   // Saturday
    var off = r
    off.enabled = false
    #expect(week.marks(off, runs: [], day: week.days[4]).isEmpty)
    #expect(
        Routine(name: "h", repoId: "p", agent: "a", prompt: "x", every: .hourly, time: 15).schedule()
            == "Every hour at :15")
}

/// An hourly routine's day on the Routines tab: what ran stays as it went, the hours gone by without a run show
/// nothing, the very next one is marked as next and only it, the rest of today and all of tomorrow as planned.
@Test func anHourlyRoutinesDayMarksOnlyTheNextHourAsNext() throws {
    let (cal, at) = try berlin()
    let week = RoutineWeek(now: try at("2026-10-29 11:14"), calendar: cal)   // a Thursday
    let r = Routine(id: "r", name: "Sweep", repoId: "p", agent: "claude", prompt: "x", every: .hourly, time: 15)
    let ran = Routine.Run(routineId: "r", due: try at("2026-10-29 09:15"), outcome: .failed, summary: "")
    let other = Routine.Run(routineId: "o", due: try at("2026-10-29 10:15"), outcome: .failed, summary: "")
    let today = week.marks(r, runs: [ran, other], day: week.days[3])
    #expect(today.first?.kind == .run(.failed) && today.first?.at == ran.due)   // another routine's run isn't its
    #expect(today.dropFirst().map(\.at) == (try (11...23).map { try at("2026-10-29 \($0):15") }))
    #expect(today.dropFirst().map(\.kind) == [.next] + Array(repeating: .planned, count: 12))
    #expect(Set(today.map(\.id)).count == today.count)   // each mark its own id: SwiftUI draws them by it
    let tomorrow = week.marks(r, runs: [], day: week.days[4])
    #expect(tomorrow.count == 24 && tomorrow.allSatisfy { $0.kind == .planned })
    var weekly = r
    weekly.every = .weekly
    weekly.weekday = 2
    weekly.time = 10 * 60
    #expect(weekly.schedule(calendar: cal).hasPrefix("Mondays at "))
}

/// A day's cell: quiet runs are one mark, the others stand beside it with the next time due, and a run that failed is
/// never behind the "+3".
@Test func aDaysCellCountsItsQuietRuns() throws {
    let (_, at) = try berlin()
    func cell(_ ran: [Routine.Run.Outcome], next: Bool = false, planned: Int = 0) throws -> [String] {
        let start = try at("2026-10-29 00:00")
        let kinds =
            ran.map(RoutineWeek.Mark.Kind.run) + (next ? [.next] : []) + Array(repeating: .planned, count: planned)
        let marks = kinds.enumerated().map { i, kind in
            let hour = start.addingTimeInterval(Double(i) * 3600)
            var run: Routine.Run?
            if case .run(let outcome) = kind { run = Routine.Run(routineId: "r", due: hour, outcome: outcome) }
            return RoutineWeek.Mark(id: "\(i)", at: hour, kind: kind, run: run)
        }
        let cell = RoutineWeek.cell(marks)
        return cell.ran.map(\.id) + (cell.quiet.isEmpty ? [] : ["\(cell.quiet.count) quiet"])
            + cell.ahead.map(\.id) + (cell.more > 0 ? ["+\(cell.more)"] : [])
    }
    #expect(try cell([.done, .done, .done]) == ["0", "1", "2"])
    #expect(try cell(Array(repeating: .done, count: 24)) == ["0", "1", "+22"])   // as before quiet runs
    #expect(try cell([], next: true, planned: 23) == ["0", "1", "+22"])
    #expect(try cell(Array(repeating: .quiet, count: 24)) == ["24 quiet"])
    #expect(try cell([.quiet, .done, .quiet], next: true, planned: 20) == ["1", "2 quiet", "3"])
    #expect(try cell([.done, .quiet, .done, .failed]) == ["3", "1 quiet", "+2"])
    #expect(try cell([.done, .done, .done, .failed]) == ["0", "3", "+2"])
}

/// The runs Kelp tells of itself, having no chat to: the missed ones, and the first of those that failed before their
/// agent started.
@Test func aRunWithNoChatIsToldOfOnce() {
    func run(_ id: String, _ outcome: Routine.Run.Outcome, of routine: String = "a", chat: String? = nil) -> Routine.Run
    {
        Routine.Run(id: id, routineId: routine, sessionId: chat, due: Date(), outcome: outcome)
    }
    let runs = [   // newest first
        run("still broken", .failed), run("another's", .failed, of: "b"), run("broken", .failed), run("quiet", .quiet),
        run("missed", .missed), run("its chat tells", .failed, chat: "s"), run("done", .done, of: "b", chat: "t")
    ]
    #expect(RoutinesEvent(routines: [], runs: runs).tellable.map(\.id) == ["another's", "broken", "missed"])
}
