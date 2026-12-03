import Core
import Foundation

/// What Artifacts Overview's bar says about the nightly sync after its count of pages: how many pages are whole on this
/// Mac and when it synced and syncs next, or what it does now that wants a look. The sync is Kelp's own chore
/// (`Routine.Chore.artifactSync`), so this line is where it shows; there's no line without one.
struct OverviewSyncLine: Equatable {
    var words: String
    /// The mark before the line while the sync works, asks or failed.
    var status: AgentStatus?
    /// The chat Show Chat opens when the sync asks or failed.
    var chat: String?
    /// Why it failed, for the line's tooltip.
    var why: String?

    /// `runs` are the latest first, as `RoutinesEvent` has them; a run missed while the Mac slept isn't the last sync.
    static func of(
        _ routine: Routine?, runs: [Routine.Run], whole: Int, now: Date = Date(), calendar: Calendar = .current
    ) -> OverviewSyncLine? {
        guard let routine else { return nil }
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
        let kept = String(localized: "\(whole) whole on this Mac")
        guard routine.enabled else {
            return OverviewSyncLine(words: kept + " · " + String(localized: "nightly sync off"))
        }
        let last = runs.first { $0.routineId == routine.id && $0.outcome != .missed }
        switch last?.outcome {
        case .running?:
            return OverviewSyncLine(
                words: String(localized: "syncing since \(time(last?.started ?? now))…"), status: .working)
        case .asked?:
            return OverviewSyncLine(
                words: String(localized: "the sync asks you something"), status: .waiting, chat: last?.sessionId)
        case .failed?:
            let at = last?.ended ?? last?.started ?? now
            return OverviewSyncLine(
                words: String(localized: "the sync failed at \(time(at))"), status: .error, chat: last?.sessionId,
                why: last?.summary)
        default:
            let next = routine.next(after: now, calendar: calendar).map { String(localized: "next at \(time($0))") }
            let synced = (last?.ended).map { ended in
                calendar.isDate(ended, inSameDayAs: now)
                    ? String(localized: "synced at \(time(ended))")
                    : String(localized: "synced \(ended.formatted(.dateTime.month(.abbreviated).day()))")
            }
            return OverviewSyncLine(
                words: ([kept] + [[synced, next].compactMap { $0 }.joined(separator: ", ")])
                    .filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }
}
