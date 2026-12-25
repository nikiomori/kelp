import Core
import DesignKit
import KelpKit
import SwiftUI

/// Something Agents Overview comes back to by itself: its name, what it is about and when. A click opens it to change.
struct LaterRow: View {
    let routine: Routine, app: AppModel
    /// Nothing runs while Agents Overview can't be talked to, so no next time is promised.
    private var on: Bool { app.settings[SettingKeys.overviewTalk] != "off" }

    var body: some View {
        Button {
            app.extensions.run("routines.edit", ["id": .string(routine.id)])
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.gapWide) {
                Image(systemName: "clock").font(.ui(TextSize.body)).foregroundStyle(.secondary)
                    .frame(width: TextSize.of(Metrics.appIcon)).accessibilityHidden(true)
                Text(verbatim: routine.name).font(.ui(TextSize.body)).layoutPriority(1)
                Text(verbatim: Self.place(routine, app)).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(verbatim: Self.when(routine, on: on)).font(.ui(TextSize.caption).monospacedDigit())
                    .foregroundStyle(.secondary).fixedSize()
            }
            .lineLimit(1)
            .padding(.horizontal, Metrics.inset).padding(.vertical, Metrics.gapWide)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PointerButtonStyle(flush: true))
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
