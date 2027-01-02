import AppKit
import Core
import CoreUsage
import Foundation
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import DesignKit
@_spi(Window) @testable import KelpKit

/// What was used on each of the last `days`: more models, projects and chats than there are colours, the first the
/// most, some of them too little for a colour, and one that has no price. One more model was not used at all.
@MainActor private func used(days: Int) -> UsageAgents.Result {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd"
    let first = Calendar.current.date(byAdding: .day, value: 1 - days, to: Date()) ?? Date()
    let dates = (0..<days).map { Calendar.current.date(byAdding: .day, value: $0, to: first) ?? first }
    func parts(_ kind: String, _ count: Int) -> [UsageAgents.Part] {
        dates.enumerated().flatMap { n, date in
            (0..<count).filter { (n + $0) % 3 > 0 }.map { at in
                UsageAgents.Part(
                    day: format.string(from: date), name: "\(kind)\(at)",
                    cost: at == count - 1 ? 0 : 90 / Double((at + 1) * (at + 1)), tokens: 1000 * (at + 1))
            }
        }
    }
    func sums(_ parts: [UsageAgents.Part]) -> [UsageAgents.Group] {
        Dictionary(grouping: parts, by: \.name)
            .map { .init(name: $0, cost: $1.reduce(0) { $0 + $1.cost }, tokens: $1.reduce(0) { $0 + $1.tokens }) }
            .sorted { ($0.cost, $0.name) > ($1.cost, $1.name) }
    }
    let all = parts("model", 14), chats = parts("chat", 12)
    return .init(
        days: all.map {
            .init(day: $0.day, agent: $0.name == "model0" ? "claude" : "codex", cost: $0.cost, tokens: $0.tokens)
        },
        agents: sums(
            all.map {
                .init(day: $0.day, name: $0.name == "model0" ? "claude" : "codex", cost: $0.cost, tokens: $0.tokens)
            }
        )
        .map {
            .init(
                id: $0.name, cost: $0.cost, tokens: $0.tokens, input: 0, output: 0, cacheWrite: 0, cacheRead: 0,
                models: [], projects: [])
        },
        models: sums(all) + [.init(name: "unused", cost: 0, tokens: 0)], projects: sums(parts("project", 11)),
        since: first.timeIntervalSince1970,
        chats: sums(chats).enumerated().map { n, chat in
            .init(
                id: chat.name, agent: "claude", title: "Chat \(chat.name)", project: "p", session: nil, cost: chat.cost,
                tokens: chat.tokens, weekCost: Double(n * 7 % 5))
        },
        parts: .init(models: all, projects: parts("project", 11), chats: chats))
}

/// The chart and the table are handed what each of them worked out for itself before, whatever is chosen on the page:
/// the rows in the table's order, their colours, and the bars with the coloured rows first.
@MainActor @Test(arguments: UsageSplit.allCases, [true, false])
func theFiguresAreWhatThePageWorkedOut(split: UsageSplit, byCost: Bool) {
    let usage = used(days: 100), order = UsageReportView.AgentOrder(by: .agent, ascending: true)
    let name = { (id: String) in id == UsageSplit.other ? "Other" : String(id.reversed()) }
    let groups: [(id: String, cost: Double, tokens: Int)] =
        switch split {
        case .agent: usage.agents.map { ($0.id, $0.cost, $0.tokens) }
        case .model: usage.models.map { ($0.name, $0.cost, $0.tokens) }
        case .project: usage.projects.map { ($0.name, $0.cost, $0.tokens) }
        case .chat: (usage.chats ?? []).map { ($0.id, $0.cost, $0.tokens) }
        }
    let parts: [UsageAgents.Part]? =
        switch split {
        case .agent: usage.days.map { .init(day: $0.day, name: $0.agent, cost: $0.cost, tokens: $0.tokens) }
        case .model: usage.parts?.models
        case .project: usage.parts?.projects
        case .chat: usage.parts?.chats
        }
    let rows = groups.filter { $0.tokens > 0 }.map { UsageSplit.Row(id: $0.id, cost: $0.cost, tokens: $0.tokens) }
    let total = usage.agents.reduce(0) { $0 + (byCost ? $1.cost : Double($1.tokens)) }
    let all = UsageSplit.withRest(
        (parts ?? []).map { ($0.day, $0.name, $0.cost, $0.tokens) },
        totals: usage.days.map { ($0.day, $0.cost, $0.tokens) })
    for (months, showsAll) in [(false, false), (false, true), (true, false), (true, true)] {
        let figures = UsageFigures(
            usage, split: split, order: order, byCost: byCost, months: months, days: 100, showsAll: showsAll,
            shares: [:], name: name)
        let shown = UsageReportView.sorted(rows, by: order, names: name, shares: [:]).prefix(showsAll ? 99 : 8)
        let coloured = UsageSplit.coloured(Array(shown), total: total, byCost: byCost, slots: 9)
        let bars = UsageSplit.bars(
            all, coloured: Set(coloured), byCost: byCost, months: months, date: UsageReportView.date)
        let place = { (id: String) in coloured.firstIndex(of: id) ?? coloured.count }
        #expect(figures.rows == rows && figures.shown == Array(shown) && figures.total == total)
        #expect(figures.coloured == coloured && figures.bars == bars)
        #expect(figures.keys == Set(bars.map(\.key)).sorted { place($0) < place($1) })
        #expect(figures.average == bars.reduce(0) { $0 + $1.value } / (months ? 12 : 100))
        for id in rows.map(\.id) + [UsageSplit.other] {
            let color = coloured.firstIndex(of: id).map { UsageReportView.palette[$0] }
            #expect(figures.color(id) == color ?? Color(nsColor: .tertiaryLabelColor))
            #expect(figures.name(id) == name(id))
        }
    }
}

/// A pointer moved over the chart names each bar once, as it comes to it, and says nothing within one: what it says
/// draws the chart again. Off the chart it names none.
@MainActor @Test(arguments: [false, true]) func thePointerNamesEachBarOnce(months: Bool) {
    final class Page { var day: Date?, told: [Date?] = [] }
    let page = Page(), calendar = Calendar.current
    let nothing = UsageAgents.Result(days: [], agents: [], models: [], projects: [], since: 0)
    let chart = UsageChart(
        figures: UsageFigures(
            nothing, split: .agent, order: .init(by: .cost, ascending: false), byCost: true, months: months, days: 30,
            showsAll: false, shares: [:], name: { $0 }),
        byCost: true, months: months, since: 0, now: Date(), weekStart: nil, amount: { "\($0)" },
        day: Binding(get: { page.day }, set: { (page.day, page.told) = ($0, page.told + [$0]) }), lit: .constant(nil))
    let places = (0..<70 * 48).map { UsageReportView.date("2026-02-20") + Double($0) * 1800 }
    for place in places { chart.pointer.wrappedValue = place }
    chart.pointer.wrappedValue = nil
    let bars = Set(
        places.compactMap {
            calendar.date(from: calendar.dateComponents(months ? [.year, .month] : [.year, .month, .day], from: $0))
        })
    #expect(page.told == bars.sorted() + [nil])
}

/// `onScreen` as wide as a pane with the Usage tab in it, and without motion: what comes in is there at once. A chart
/// at the start of its fade stands still too, and so looks done.
@MainActor private func inPane(_ view: NSView, height: CGFloat) -> NSWindow {
    let window = onScreen(view, reduced: true)
    window.setContentSize(NSSize(width: 900, height: height))
    view.frame = NSRect(x: 0, y: 0, width: 900, height: height)
    return window
}

extension OneAtATime {
    /// The pointed moment's column is filled again with its title, and the others are left as they are. A new text size
    /// fills them all: the cells are in it.
    @Test func aNewTitleFillsItsColumnAlone() {
        defer { TextSize.apply(nil) }
        func table(_ title: String, cells width: CGFloat) -> UsageGroupTable {
            let cell = AnyView(Color.clear.frame(width: width, height: 5))
            return UsageGroupTable(
                ids: ["claude"], cells: ["claude": [cell, cell]], stamp: "a", nameTitle: "Limit",
                autosave: "UsageTitles", order: .constant(.init(by: .cost, ascending: false)),
                columns: [.name, .pointed], titles: [.pointed: title], sorts: false)
        }
        let rows = UsageGroupTable.Coordinator()
        let window = inPane(rows.make(table("9 AM", cells: 10)), height: 100)
        defer { offScreen(window) }
        func widths() -> [CGFloat?] {
            window.contentView?.layoutSubtreeIfNeeded()
            return (0..<2).map {
                (rows.list.view(atColumn: $0, row: 0, makeIfNecessary: false) as? UsageGroupTable.HostCell)?
                    .host.fittingSize.width
            }
        }
        #expect(widths() == [10, 10])
        rows.show(table("9 AM", cells: 20))
        #expect(widths() == [10, 10])
        rows.show(table("10 AM", cells: 20))
        #expect(widths() == [10, 20])
        TextSize.apply("larger")
        rows.show(table("10 AM", cells: 30))
        #expect(widths() == [30, 30])
    }

    /// A row under the pointer lights its part of the chart over the table, and only the chart is drawn for it: the
    /// page would show the table's hidden column again. A new reading does draw the page, and a new text size gets to
    /// both charts with nothing read anew.
    @Test func thePointerDrawsTheChartAlone() async throws {
        let service = try UsageService("project", answers: used(days: 30))
        defer {
            service.done()
            TextSize.apply(nil)
        }
        func read(_ percent: Double) {
            let limits = ["week", "week · Fable"].enumerated().map { n, kind in
                UsageGet.Limit(kind: kind, percent: percent + Double(n), resets: "5am")
            }
            service.app.land(LimitsEvent(usage: .init(claude: [], codex: [], plans: ["openrouter": limits])))
        }
        read(40)
        let host = NSHostingView(rootView: UsageReportView(app: service.app)), window = inPane(host, height: 1400)
        defer { offScreen(window) }
        /// The plans' key and the History's table, each under its chart.
        func tables() -> [UsageGroupTable.ToggleTable] {
            host.layoutSubtreeIfNeeded()
            return host.allSubviews(of: UsageGroupTable.ToggleTable.self)
        }
        /// The picture of the chart over `table`, with the week lines' names that stand on it. Nil while it is empty: the
        /// History's has nothing in it for its first moments.
        func chart(_ table: NSTableView) -> Data? {
            host.layoutSubtreeIfNeeded()
            let top = host.convert(table.enclosingScrollView?.bounds ?? .zero, from: table.enclosingScrollView).minY
            let height = UsageReportView.chartHeight + Metrics.inset + Metrics.gapWide
            let place = NSRect(x: 0, y: top - height, width: host.bounds.width, height: height)
            guard let map = host.bitmapImageRepForCachingDisplay(in: place) else { return nil }
            let empty = map.tiffRepresentation
            host.cacheDisplay(in: place, to: map)
            return map.tiffRepresentation == empty ? nil : map.tiffRepresentation
        }
        var charts: [Data?] = []
        let isIn = try await waitFor(30) {   // both drawn, and standing still
            let now = tables().map(chart)
            defer { charts = now }
            return now.count == 2 && now == charts && !now.contains(nil)
        }
        try #require(isIn)
        let shown = tables()
        for (table, before) in zip(shown, charts) {
            table.tableColumns[1].isHidden = true
            table.hovered(1)
            #expect(chart(table) != before)
            #expect(table.tableColumns[1].isHidden, "the page was drawn too")
            table.hovered(-1)
        }
        read(50)
        let drawn = shown.map(chart)
        #expect(shown.allSatisfy { !$0.tableColumns[1].isHidden })
        // Nothing is awaited until the size is back: the other tests' text would be larger too.
        TextSize.apply("larger")
        service.app.settings.apply([SettingKeys.textSize.key: "larger"])
        for (table, before) in zip(shown, drawn) { #expect(chart(table) != before) }
    }
}
