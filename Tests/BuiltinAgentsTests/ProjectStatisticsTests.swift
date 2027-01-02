import AppKit
import Core
import CoreUsage
import DesignKit
import Foundation
import SwiftUI
import TestSupport
import Testing
import os

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private typealias Day = UsageProject.Day

private func statistics(
    _ days: [UsageProject.Day], commits: Int = 0, chats: Int = 0, agents: [UsageAgents.Group] = []
) -> UsageProject.Result {
    UsageProject.Result(since: "2025-12-15", days: days, commits: commits, chats: chats, agents: agents)
}

/// A day's shade is the quarter of the days with a cost it is in, so one huge day leaves the others apart. A day with
/// commits and no cost has none, and a year with no cost at all has no calendar.
@MainActor @Test func aDaysShadeIsItsQuarterOfTheYear() throws {
    let now = UsageReportView.date("2026-12-17")
    let costs = [1.0, 2, 3, 5000, 0]   // Monday to Friday of the first week
    let days = costs.enumerated().map { n, cost in
        Day(day: "2025-12-\(15 + n)", commits: 1, chats: 0, cost: cost)
    }
    let year = ProjectYear(statistics(days), now: now)
    #expect((0..<7).map { year.shade(.init(week: 0, weekday: $0)) } == [1, 2, 3, 4, 0, 0, 0])
    #expect(!year.isEmpty && ProjectYear(statistics([days[4]]), now: now).isEmpty)
    let alone = ProjectYear(statistics([days[0]]), now: now)
    #expect(alone.shade(.init(week: 0, weekday: 0)) == 4)
}

/// The calendar ends today, its days are where their dates are, and a month is named over the week of its first Monday
/// unless it has only just begun.
@MainActor @Test func theCalendarEndsToday() {
    let year = ProjectYear(statistics([]), now: UsageReportView.date("2026-12-17"))   // a Thursday
    #expect(year.today == .init(week: 52, weekday: 3))
    #expect(
        year.holds(year.today) && !year.holds(.init(week: 52, weekday: 4)) && !year.holds(.init(week: -1, weekday: 0)))
    #expect(year.date(.init(week: 49, weekday: 3)) == UsageReportView.date("2026-11-26"))
    let months = year.months(from: 0).map(\.week)
    #expect(months.count == 11 && months.first == 3 && months.last == 46)   // January 5 to November 2, not December 7
    #expect(year.months(from: 25).first?.week == 29)   // June 8 is its second Monday, July 6 its first
}

@MainActor @Test(arguments: [(53, 12), (33, 7), (30, 6), (2, 1)])
func theHeadingCountsWholeMonths(weeks: Int, months: Int) { #expect(ProjectYear.months(in: weeks) == months) }

/// The last 30 days say only what there is: a zero is left out, and so is the share of a cost there isn't.
@MainActor @Test func aZeroIsLeftOutOfTheFigures() {
    let name = { (id: String) in id == "claude" ? "Claude Code" : id }
    let agents = [UsageAgents.Group(name: "claude", cost: 810, tokens: 9), .init(name: "codex", cost: 190, tokens: 1)]
    let all = ProjectStatistics.figures(statistics([], commits: 1977, chats: 142, agents: agents), name: name)
    #expect(all.map(\.number) == [1977.formatted(), "142", "$1,000", "81%"])
    #expect(all.map(\.words) == ["commits", "chats", "at API prices", "by Claude Code"])
    #expect(ProjectStatistics.figures(statistics([], commits: 3), name: name).map(\.words) == ["commits"])
    let free = statistics([], chats: 2, agents: [.init(name: "local", cost: 0, tokens: 5)])
    #expect(ProjectStatistics.figures(free, name: name).map(\.words) == ["chats"])
}

/// A count's number and words part wherever the language puts them together.
@MainActor
@Test(arguments: [
    ("1,977 commits", "1,977", "commits"), ("1\u{a0}977 коммитов", "1\u{a0}977", "коммитов"),
    ("142件のチャット", "142", "件のチャット")
])
func aCountPartsIntoNumberAndWords(text: String, number: String, words: String) {
    #expect(ProjectStatistics.counted(text) == .init(number: number, words: words))
}

/// In a narrow pane the block is as tall as its two rows of figures need.
@MainActor @Test func theBlockIsAsTallAsItsFiguresAtItsWidth() {
    let agents = [UsageAgents.Group(name: "claude", cost: 8, tokens: 9)],
        read = statistics([], commits: 3, chats: 2, agents: agents)
    let host = StatisticsHost(
        rootView: ProjectStatistics(statistics: read, year: ProjectYear(read), agentName: { $0 }, open: {}))
    func height(_ width: CGFloat) -> CGFloat {
        host.setFrameSize(NSSize(width: width, height: 100))
        return host.intrinsicContentSize.height
    }
    let wide = height(Metrics.pageColumn)
    #expect(height(352) > wide + Metrics.inset && height(Metrics.pageColumn) == wide)
    #expect(host.contentCompressionResistancePriority(for: .vertical) == .required)   // a low page scrolls instead
}

@MainActor @Test func aDaysCardLeavesOutZeros() {
    #expect(
        ProjectStatistics.lines(Day(day: "2026-11-26", commits: 20, chats: 4, cost: 38)) == [
            "20 commits · 4 chats", "$38 at API prices"
        ])
    #expect(ProjectStatistics.lines(Day(day: "2026-11-26", commits: 3, chats: 0, cost: 0)) == ["3 commits"])
    #expect(ProjectStatistics.lines(nil).isEmpty)
}

/// A service that takes every call, and the usage reads it was asked for, by their `param`. It answers those with
/// `usage`, when it is given some, and nothing else.
@MainActor struct UsageService {
    let app = AppModel(builtins: [])
    let asked = OSAllocatedUnfairLock(initialState: [String]())
    private let server: Int32, path: String, client: RPCClient

    init(_ param: String, answers usage: UsageAgents.Result? = nil) throws {
        _ = testHome
        let answer = try usage.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        path = tmp().path + "/kelp-narrow-\(getpid()).sock"
        server = try Unix.listen(path)
        Thread.detachNewThread { [server, asked] in   // until the app's client hangs up (the test's end)
            let fd = accept(server, nil, nil)
            defer { close(fd) }
            var lines = LineBuffer(), buf = [UInt8](repeating: 0, count: 65536)
            while case let n = read(fd, &buf, buf.count), n > 0 {
                for line in lines.append(Data(buf[0..<n])) {
                    guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                        m["method"] as? String == UsageAgents.name, let params = m["params"] as? [String: Any]
                    else { continue }
                    let value = params[param] as? String ?? ""
                    asked.withLock { $0.append(value) }
                    guard let answer, let id = m["id"] as? Int else { continue }
                    _ = Unix.writeAll(fd, Data((#"{"jsonrpc":"2.0","id":\#(id),"result":\#(answer)}"# + "\n").utf8))
                }
            }
        }
        client = try RPCClient(socket: path)
        app.daemon.use(client)
    }
    func done() {
        client.close()
        close(server)
        unlink(path)
    }
}

/// Usage opens narrowed to what was clicked, a project's statistics or an agent's limits: the tab takes it and asks for
/// that alone.
@MainActor @Test(arguments: [("project", .project("app")), ("agent", .agent("app"))] as [(String, UsageNarrowing.Only)])
func usageOpensNarrowed(param: String, only: UsageNarrowing.Only) async throws {
    let service = try UsageService(param)
    defer { service.done() }
    let narrowing = service.app.part(UsageNarrowing.init)
    narrowing.only = only
    let host = NSHostingView(rootView: UsageReportView(app: service.app))
    let window = onScreen(host)
    defer { offScreen(window) }
    host.layoutSubtreeIfNeeded()
    #expect(try await waitFor(30) { service.asked.withLock { $0.contains("app") } })
    #expect(narrowing.only == nil)   // taken, so Show All isn't undone by it
}

/// Usage narrowed while it still reads: the read it gave up says nothing, so the page waits for the new one (its
/// spinner) instead of saying there were no conversations.
@MainActor @Test func aReadGivenUpLeavesUsageWaiting() async throws {
    let service = try UsageService("project")
    defer { service.done() }
    let host = NSHostingView(rootView: UsageReportView(app: service.app))
    let window = onScreen(host)
    defer { offScreen(window) }
    host.layoutSubtreeIfNeeded()
    #expect(try await waitFor(30) { service.asked.withLock { $0 == [""] } })
    service.app.part(UsageNarrowing.init).only = .project("app")
    #expect(try await waitFor(30) { service.asked.withLock { $0.contains("app") } })
    func waits(_ view: NSView) -> Bool { view is Spinner || view.subviews.contains(where: waits) }
    #expect(
        try await waitFor(10) {
            host.layoutSubtreeIfNeeded()
            return waits(host)
        })
}
