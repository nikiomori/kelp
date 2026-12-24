import Core
import Foundation
import UserNotifications

extension Notifier {
    /// Posts a banner for each routine run that has no chat to tell of it (`RoutinesEvent.tellable`): one that didn't
    /// happen because the Mac slept or Kelp was off, when its routine skips such runs, and one that failed before its
    /// agent started. The banner opens the project's routines. Runs already listed when Kelp opened aren't news.
    func tellRuns() {
        guard let event = app.latest(RoutinesEvent.self) else { return }
        let news = event.tellable
        defer { runsTold = (runsTold ?? []).union(news.map(\.id)) }
        guard let told = runsTold else { return }
        for run in news where !told.contains(run.id) {
            guard let routine = event.routines.first(where: { $0.id == run.routineId }) else { continue }
            let content = UNMutableNotificationContent()
            content.title = String(
                localized: "\(routine.name) didn’t run at \(run.due.formatted(date: .omitted, time: .shortened))")
            content.body =
                run.outcome == .failed
                ? run.summary
                : String(localized: "The Mac was asleep or Kelp wasn’t running. Run Now is on its Routines tab.")
            content.userInfo = ["uri": "routines:\(routine.repoId)"]
            alert("missed-\(run.id)") { [self] in deliver("missed-\(run.id)", content) }
        }
    }
}
