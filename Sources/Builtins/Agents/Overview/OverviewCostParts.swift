import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI
import WorkbenchKit

/// The mark of a piece of work: ✓ when it is done, the working ring, or a ring for what isn't done.
struct TaskMark: View {
    let state: OverviewTask.State
    var body: some View {
        Group {
            switch state {
            case .done:
                Image(systemName: "checkmark").foregroundStyle(Color.textGreen).accessibilityLabel(Text("Done"))
            case .working: StatusIcon(status: .working)
            case .ready, .asks, .open:
                Image(systemName: "circle").foregroundStyle(.secondary).accessibilityLabel(Text("Not Done"))
            }
        }
        .font(.symbol(Metrics.iconTiny)).frame(width: TextSize.of(Metrics.mark), height: TextSize.of(Metrics.mark))
    }
}

extension OverviewTask {
    /// Opens its pull request, or the chat that did most of it.
    @MainActor func open(_ app: AppModel) {
        if let pr, let repo {
            app.workbench.open(TabURI.pullRequest(repo: repo, number: pr.number), project: repo)
        } else if let session = chats.lazy.compactMap(\.session).first(where: { app.session($0) != nil }) {
            app.workbench.focus(session: session)
        } else {
            NSSound.beep()
        }
    }

    /// Why it isn't done yet, or nil when it is.
    var waits: String? {
        switch state {
        case .done: nil
        case .ready: String(localized: "ready to merge")
        case .asks: String(localized: "asks you")
        case .working: String(localized: "working")
        case .open:
            pr.map { pr in
                pr.checks.failed > 0
                    ? String(localized: "checks failed")
                    : pr.checks.pending > 0 ? String(localized: "checks running") : pr.stateWord.lowercased()
            }
        }
    }
}

/// How a plan's week goes: "lasts until its reset on Fri", or in orange when it won't.
struct PlanWeek {
    var text: String, ink: Color

    @MainActor init?(_ app: AppModel, agent: String, now: Date = Date()) {
        guard let row = UsageView.rows(app).first(where: { $0.id == agent }), let line = UsageReportView.week(row)
        else { return nil }
        self.init(
            PlanOutlook.of(line, agent: agent, stale: row.stale, forecast: LimitWatch.of(app).forecast, now: now),
            reset: line.resetAt)
    }

    init?(_ outlook: PlanOutlook, reset: Date?) {
        guard let reset else { return nil }
        let day = reset.formatted(.dateTime.weekday(.abbreviated))
        ink = outlook.color
        switch outlook {
        case .usedUp: text = String(localized: "used up until \(day)")
        case .fullBefore(let full):
            let out = full.formatted(.dateTime.weekday(.abbreviated))
            let days = Calendar.current.dateComponents([.day], from: full, to: reset).day ?? 0
            text =
                days == 0
                ? String(localized: "runs out on \(out), just before its reset")
                : days == 1
                    ? String(localized: "runs out on \(out), a day before its reset")
                    : String(localized: "runs out on \(out), \(days) days before its reset")
        case .atReset: text = String(localized: "lasts until its reset on \(day)")
        case .unknown: text = String(localized: "resets on \(day)")
        }
    }
}

/// Now's line on what came of the day, and what the API was paid for it. A click opens Today.
struct OverviewDone: View {
    let costs: OverviewCosts, since: Date
    let open: () -> Void

    static func shows(_ costs: OverviewCosts?, since: Date) -> Bool {
        costs.map { $0.done(since: since) + $0.ready > 0 || $0.spentToday > 0 } ?? false
    }

    var body: some View {
        let done = costs.done(since: since), ready = costs.ready
        Button(action: open) {
            HStack(spacing: Metrics.gapWide) {
                TaskMark(state: done > 0 ? .done(since) : .open)
                HStack(spacing: Metrics.gap) {
                    if done > 0 || ready == 0 { Text("**\(done) done** today") }
                    if done > 0, ready > 0 { Text(verbatim: "·").foregroundStyle(.tertiary) }
                    if ready > 0 { Text("**\(ready)** ready to merge") }
                }
                Spacer(minLength: 0)
                if costs.spentToday > 0 { Text("**\(OverviewSpent.money(costs.spentToday))** spent today") }
                Image(systemName: "chevron.right").font(.symbol(Metrics.iconTiny)).foregroundStyle(.tertiary)
            }
            .font(.ui(TextSize.body).monospacedDigit()).lineLimit(1)
            .padding(.horizontal, Metrics.inset).frame(minHeight: TextSize.of(Metrics.rowCard))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .groupCard()
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusMD, style: .continuous))
    }
}

extension PlanWeek {
    /// How much of the agent's plan week is used, from 0 to 1.
    @MainActor static func used(_ app: AppModel, agent: String) -> Double {
        UsageView.rows(app).first { $0.id == agent }.flatMap(UsageReportView.week)?.used ?? 0
    }
}

extension OverviewPay {
    /// A price: dollars the API was paid, or "≈" what it would have been.
    func words(_ price: Double) -> String { self == .api ? OverviewSpent.money(price) : OverviewSpent.about(price) }
    /// The share of the plan's week an amount is, for its tooltip; "" without a plan.
    @MainActor func share(_ amount: OverviewAmount, _ app: AppModel) -> String {
        OverviewSpent(self, amount).ofWeeks(app.catalog.name) ?? ""
    }
}
