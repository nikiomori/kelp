import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// How much of the agents' plans is used, at the end of the sidebar's foot line: each agent's logo and its week's share
/// ("72%") on a thin meter, or only the fullest agent's, by a setting. Its tooltip has every limit; a click opens
/// Usage, with the bars. The foot's right-click menu hides an agent. The numbers come from the agents' own /usage
/// screens (Claude Code, Grok, Antigravity, Kimi, Copilot, Cursor, oh-my-pi; the daemon reads them) and from Codex's
/// app server (or its session logs, when they are newer). Agents that don't report limits aren't listed.
struct UsageView: View {
    struct Line: Equatable {   // `used` is a share from 0 to 1
        var label: String
        var used: Double
        var resets: String?
        var resetAt: Date?
        /// How long the limit's window is, or nil when it isn't known, in which case there is no pace tick.
        var window: TimeInterval?
        var kind = ""

        /// Returns how much of the window has gone, which is where the bar would be now at an even pace, or nil when
        /// that can't be told.
        func pace(now: Date = Date()) -> Double? {
            guard let resetAt, let window, window > 0 else { return nil }
            let left = resetAt.timeIntervalSince(now)
            return left > 0 && left <= window ? 1 - left / window : nil
        }

        /// Returns the reset time shown beside the bar. Only a reset within 12 hours is shown, because it says when
        /// work can go on today. Later resets are in the card.
        func soon(now: Date = Date()) -> String? {
            guard let resetAt, let resets else { return nil }
            let left = resetAt.timeIntervalSince(now)
            return left > 0 && left < 12 * 3600 ? resets : nil
        }
    }
    struct Row: Identifiable, Equatable {
        var id: String, name: String, fullName: String
        var lines: [Line] = []
        /// When the numbers were read, or nil when that is unknown. Numbers older than half an hour say how old they
        /// are, because Codex reads its limits only when it is used.
        var readAt: Date?
        var stale: Bool { readAt.map { Date().timeIntervalSince($0) > 1800 } ?? false }
        var main: Line? { lines.max { $0.used < $1.used } }
    }
    let app: AppModel
    /// Whether to draw the divider above the view, against the sidebar's rows. The preview in Settings has none.
    private let ruled: Bool
    /// `rows` stand in for the daemon's readings until it has sent some (a test's).
    init(app: AppModel, ruled: Bool = true, rows: [Row] = []) {
        self.app = app
        self.ruled = ruled
        _rows = State(initialValue: rows)
    }
    @State private var rows: [Row]

    /// The agents that have used any of their plans and aren't hidden from the foot (`visible`).
    private var used: [Row] { Self.visible(rows, hidden: app.settings[SettingKeys.usageHiddenAgents]) }
    private var fullest: [Row] { used.max { ($0.main?.used ?? 0) < ($1.main?.used ?? 0) }.map { [$0] } ?? [] }
    private var all: Bool { app.settings[SettingKeys.usageLimits] != "fullest" }
    /// The rows shown, as chosen in Settings › Agents or the footer's right-click menu. There are none once plan limits
    /// are turned off.
    private var shown: [Row] {
        guard app.settings[SettingKeys.readPlans] else { return [] }
        return all ? Self.byUse(used) : fullest
    }
    /// The fullest plan first: a foot short of room drops from the end.
    nonisolated static func byUse(_ rows: [Row]) -> [Row] { rows.sorted { headline($0) > headline($1) } }

    var body: some View {
        // The loader hangs off a container that always exists, because on an EmptyView it would never run.
        HStack(spacing: 0) {
            if !shown.isEmpty {
                // Redraws every minute, because a reading ages even while nothing else changes.
                TimelineView(.periodic(from: .now, by: 60)) { _ in numbers }
            } else if !ruled {
                // The preview in Settings is a row of the card, so it says why it's empty rather than leaving a blank
                // strip.
                Text(
                    app.settings[SettingKeys.readPlans]
                        ? String(localized: "No plan used yet: the limits show here once an agent has used some.")
                        : String(localized: "Plan limits are off.")
                ).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // The limits are watched while the view is shown, so the daemon says when a plan reading or the token count
        // changed.
        .onAppear {
            app.watch(.limits)
            load()
        }
        .onDisappear { app.unwatch(.limits) }
        .onChange(of: app.latest(LimitsEvent.self)?.usage) { load() }
        .onChange(of: app.availability.ids) { load() }
    }

    /// Each agent's logo and its plan's use ("72%") in full ink, on a thin meter that fills as the plan does; the share
    /// and its meter orange from 70 and red from 90. Short of room, the emptiest agents go first: the line never runs
    /// over the profile before it, and Usage has them all. A click opens Usage; the tooltip has every limit and when it
    /// resets.
    private var numbers: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: shown.count, to: 0, by: -1)), id: \.self) { count in
                agents(Array(shown.prefix(count)))
            }
        }
        .font(Font(SidebarInk.of(app).font))
    }

    private func agents(_ rows: [Row]) -> some View {
        let ink = SidebarInk.of(app)
        return HStack(spacing: Metrics.gapWide + Metrics.gapTight) {
            ForEach(rows) { row in
                let used = Self.headline(row)
                Button {
                    app.extensions.run("agents.usage")
                } label: {
                    HStack(spacing: Metrics.gapTight) {
                        if let icon = app.catalog.icon(row.id, size: Metrics.appIcon) { Image(nsImage: icon) }
                        Text((row.stale ? "~" : "") + Self.percent(used)).monospacedDigit()
                            .foregroundStyle(used >= 0.7 ? Self.textTint(used) : Color(nsColor: ink(.full)))
                    }
                    .padding(.bottom, Metrics.gapTight)
                    .overlay(alignment: .bottom) {
                        MeterBar(share: used, tint: MeterBar.tint(used), height: Metrics.meterThin)
                    }
                }
                .buttonStyle(.plain)
                .help(Self.details(row))
                .accessibilityLabel(String(localized: "\(row.fullName): \(Self.percent(used)) used"))
            }
        }
        .fixedSize()
    }

    /// The share the foot says for an agent: its week's, or its fullest limit when it has no weekly one.
    nonisolated static func headline(_ row: Row) -> Double {
        (row.lines.first { $0.kind == "week" } ?? row.main)?.used ?? 0
    }

    /// The tooltip: each limit, its share and when it resets, a line each, and how old an old reading is.
    nonisolated static func details(_ row: Row) -> String {
        let lines = row.lines.map { line in
            [line.label + " " + percent(line.used), line.resets].compactMap { $0 }.joined(separator: " · ")
        }
        return ([row.fullName] + lines).joined(separator: "\n")
    }

    /// Returns the agents that have used any of their plans, because a row at 0% says nothing, less those hidden from
    /// the foot's menu. When every one of them is hidden, it returns them all, so the foot (and its menu, the way back)
    /// doesn't go.
    nonisolated static func visible(_ rows: [Row], hidden: [String]) -> [Row] {
        let used = rows.filter { ($0.main?.used ?? 0) > 0 }, kept = used.filter { !hidden.contains($0.id) }
        return kept.isEmpty ? used : kept
    }

    /// The one spelling of a share as a percent, "42%", for the bars, the cards and the notes (`PlanNote`, which isn't
    /// on the main actor).
    nonisolated static func percent(_ used: Double) -> String { "\(Int((used * 100).rounded()))%" }

    /// The percent beside the bar (`MeterBar.tint`), at the same steps but in the text shades, which keep 4.5:1 on a
    /// light window where the system's red and orange don't.
    static func textTint(_ share: Double) -> Color {
        share >= 0.9 ? .textRed : share >= 0.7 ? .textOrange : .primary
    }

    private func load() {
        guard app.latest(LimitsEvent.self)?.usage != nil else { return }
        let next = Self.rows(app)
        if next != rows { rows = next }
    }

    static func rows(_ app: AppModel) -> [Row] {
        guard let usage = app.latest(LimitsEvent.self)?.usage else { return [] }
        return app.catalog.installed.compactMap { agent -> Row? in
            var row = Row(id: agent.id, name: Self.short(agent.name), fullName: agent.name)
            row.readAt = usage.plansReadAt?[agent.id].map { Date(timeIntervalSince1970: $0) }
            switch agent.id {
            case Session.claudeAgent:
                // From its /usage screen or else from the percentages a session printed.
                row.lines = lines(usage.plans?[Session.claudeAgent] ?? usage.claudeLimits ?? [])
                if row.readAt == nil {
                    row.readAt = usage.claudeLimits?.compactMap(\.observedAt).max().map {
                        Date(timeIntervalSince1970: $0)
                    }
                }
            // Codex logs its limits only when it is used, so an old reading says how old it is.
            case Session.codexAgent:
                row.lines = Self.codex(usage)
                row.readAt = usage.codex.first.map { Date(timeIntervalSince1970: $0.observedAt) }
            default: row.lines = Self.lines(usage.plans?[agent.id] ?? [])
            }
            return row.lines.isEmpty ? nil : row
        }
    }

    /// Shortens an agent's name, such as "Claude Code" → "Claude", "Cursor Agent" → "Cursor" and "GitHub Copilot" →
    /// "Copilot", to make room for three in a sidebar.
    static func short(_ name: String) -> String {
        let shortName = name.hasPrefix("GitHub ") ? String(name.dropFirst(7)) : name
        return [" Code", " CLI", " Agent"].reduce(shortName) { $0.hasSuffix($1) ? String($0.dropLast($1.count)) : $0 }
    }

    /// Turns readings into lines. The daemon passes each reading with a kind ("session", "week", "week · Fable",
    /// "Gemini week"), a percent and a reset time.
    private static func lines(_ readings: [UsageGet.Limit]) -> [Line] {
        readings.map { reading in
            Line(
                label: label(reading.kind), used: reading.percent / 100,
                resets: reading.resets.map { ResetTime.shown($0) },
                resetAt: reading.resets.flatMap { ResetTime.parse($0) }, window: UsageGet.window(reading.kind),
                kind: reading.kind)
        }
    }

    nonisolated static func label(_ kind: String) -> String {
        kind == "session"
            ? String(localized: "5 hours")
            : kind == "week"
                ? String(localized: "Week")
                : kind == "month"
                    ? String(localized: "Month")
                    : kind.hasPrefix("week · ")
                        ? String(localized: "Week, \(String(kind.dropFirst(7)))")
                        : kind.prefix(1).uppercased() + kind.dropFirst()
    }

    private static func codex(_ usage: UsageGet.Result) -> [Line] {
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

extension UsageView {
    /// The note shown beside each agent where agents are chosen (`Contributions.plans`). There are none once plan
    /// limits are turned off.
    static func notes(_ app: AppModel) -> [String: PlanNote] {
        guard app.settings[SettingKeys.readPlans] else { return [:] }
        return Dictionary(
            rows(app).compactMap { row in
                PlanNote(
                    fullest: row.main.map { (label: $0.label, used: $0.used, resets: $0.resets) }, readAt: row.readAt
                )
                .map { (row.id, $0) }
            }, uniquingKeysWith: { a, _ in a })
    }
}

extension View {
    /// Keeps the agents' plan limits coming while this is shown (`UsageView.plans`).
    func watchingPlans(_ app: AppModel) -> some View {
        onAppear { app.watch(.limits) }.onDisappear { app.unwatch(.limits) }
    }
}
