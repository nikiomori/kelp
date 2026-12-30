import Core
import DesignKit
import KelpKit
import SwiftUI

/// Tasks the user keeps for later: a click shows them, to start them.
struct KeptRow: View {
    let tree: TaskTree, project: String, app: AppModel, selected: Bool, show: () -> Void

    var body: some View {
        StageRow(selected: selected, filled: true, show: show) {
            HStack(spacing: Metrics.gapWide) {
                Text(verbatim: tree.name).font(.ui(TextSize.row, weight: .medium))
                Spacer(minLength: 0)
                Text(verbatim: project).font(.ui(TextSize.caption)).foregroundStyle(.secondary).fixedSize()
            }
            .lineLimit(1)
        }
        .contextMenu { StopGoal(tree: tree, app: app) }
    }
}

/// Something Agents Overview comes back to by itself: its name and when. A click opens it to change.
struct LaterRow: View {
    let routine: Routine, app: AppModel
    /// The agent that comes back to it.
    let agent: String
    /// Nothing runs while Agents Overview can't be talked to, so no next time is promised.
    private var on: Bool { app.settings[SettingKeys.overviewTalk] != "off" }

    var body: some View {
        Button {
            app.extensions.run("routines.edit", ["id": .string(routine.id)])
        } label: {
            HStack(spacing: Metrics.gapWide) {
                Text(verbatim: routine.name).font(.ui(TextSize.row, weight: .medium))
                Spacer(minLength: 0)
                HStack(spacing: Metrics.gapTight) {
                    AgentLogo(app: app, agent: agent)
                    Text(verbatim: on ? Self.next(routine) : routine.schedule())
                        .font(.ui(TextSize.caption).monospacedDigit()).foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            .lineLimit(1)
            .padding(.horizontal, Metrics.gap).frame(minHeight: TextSize.of(Metrics.rowSection))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
        .help([Self.place(routine, app), Self.when(routine, on: on)].joined(separator: "\n"))
        .contextMenu {
            Button(String(localized: "Run Now")) { Task { await app.call(RoutineRun(id: routine.id)) } }
            Button(String(localized: "Delete…")) { delete() }
        }
    }

    private func delete() {
        let (app, routine) = (app, routine)
        Task {
            guard
                await confirm(
                    String(localized: "Delete “\(routine.name)”?"),
                    detail: String(localized: "Agents Overview won’t come back to it."),
                    action: String(localized: "Delete"), destructive: true)
            else { return }
            await app.call(RoutineDelete(id: routine.id))
        }
    }

    static func place(_ routine: Routine, _ app: AppModel) -> String {
        routine.allProjects == true ? String(localized: "all projects") : app.repo(routine.repoId)?.name ?? ""
    }

    /// "tomorrow, 9:00", or its weekday, or a date when it is over six days away.
    static func next(_ routine: Routine, now: Date = Date()) -> String {
        guard let next = routine.next(after: now) else { return "" }
        let time = next.formatted(.dateTime.hour().minute())
        let days =
            Calendar.current.dateComponents(
                [.day], from: Calendar.current.startOfDay(for: now), to: Calendar.current.startOfDay(for: next)
            ).day ?? 0
        if days == 0 { return String(localized: "today, \(time)") }
        if days == 1 { return String(localized: "tomorrow, \(time)") }
        let day: Date.FormatStyle = days < 7 ? .dateTime.weekday(.wide) : .dateTime.month(.abbreviated).day()
        return "\(next.formatted(day)), \(time)"
    }

    /// "Weekdays at 9:00 · next Fri", "Once · Mon 9:00", or a date when it is over six days away.
    static func when(_ routine: Routine, on: Bool = true, now: Date = Date()) -> String {
        guard let next = routine.next(after: now) else { return "" }
        let near = next.timeIntervalSince(now) < 6 * 86400
        let day: Date.FormatStyle = near ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated).day()
        guard routine.once == nil else {
            return String(localized: "Once · \(next.formatted(day.hour().minute()))")
        }
        guard on, routine.every != .hourly else { return routine.schedule() }
        return String(localized: "\(routine.schedule()) · next \(next.formatted(day))")
    }
}

extension RoutinesEvent {
    /// What Agents Overview comes back to that is still to come, the soonest first.
    func later(now: Date = Date()) -> [Routine] {
        routines.filter { $0.chore == .overview && $0.enabled }
            .compactMap { routine in routine.next(after: now).map { (routine, $0) } }
            .sorted { $0.1 < $1.1 }.map(\.0)
    }
}

extension OverviewModel {
    /// What Agents Overview comes back to, the soonest first.
    var later: [Routine] { app.latest(RoutinesEvent.self)?.later() ?? [] }

    /// What Agents Overview last told by itself today, as a chat that finished: its words and when. nil while its chat
    /// works or asks, or is open beside the page.
    func told(beside: String?) -> OverviewCard? {
        guard let event = app.latest(RoutinesEvent.self),
            let chat = app.workbench.overviewChat, chat.id != beside,
            ![.working, .waiting, .error].contains(chat.shownStatus),
            let run = event.runs.first(where: { $0.sessionId == chat.id && $0.outcome == .done }),
            let ended = run.ended, ended >= today,
            let routine = event.routines.first(where: { $0.id == run.routineId })
        else { return nil }
        var said = chat
        said.unread = chat.unread && chat.planned(app) != nil
        (said.summary, said.statusAt) = (run.summary, ended)
        return OverviewCard(
            session: said, project: LaterRow.place(routine, app), folder: "", uncommitted: [], worked: true)
    }
}
