import Core
import DesignKit
import KelpKit
import SwiftUI

/// The Disk Usage tab's choice of cleaning by itself, and what that last did. The days hold for every project on this
/// Mac, and the checkbox leaves this one out.
struct DiskAutoClean: View {
    static let builds = [0, 3, 7, 30], scratch = [0, 7, 30]   // scratch is kept for a week whatever is chosen
    let app: AppModel, repoId: String, last: AutoClean?

    var body: some View {
        let on =
            app.settings[SettingKeys.cleanBuildsAfterDays] > 0 || app.settings[SettingKeys.cleanScratchAfterDays] > 0
        let leftOut = app.uiState.strings(Repo.notCleanedKey).contains(repoId)
        VStack(alignment: .leading, spacing: Metrics.gapWide) {
            Text("Clean by itself").fontWeight(.semibold)
            days(
                String(localized: "Builds unused for"), SettingKeys.cleanBuildsAfterDays, Self.builds,
                help: String(localized: "Once a day, in every project on this Mac. Builds are deleted for good."))
            days(
                String(localized: "Chats’ scratch untouched for"), SettingKeys.cleanScratchAfterDays, Self.scratch,
                help: String(localized: "Once a day, in every project on this Mac. Scratch goes to the Trash."))
            Toggle(
                String(localized: "Clean this project too"), isOn: Binding(get: { !leftOut }, set: { include($0) })
            )
            .toggleStyle(.checkbox).disabled(!on)
            if on, !leftOut {
                Text(DiskNames.byItself(last)).font(.ui(TextSize.caption)).foregroundStyle(.secondary)
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.ui(TextSize.body))
        .padding(Metrics.inset)
    }

    private func days(_ title: String, _ setting: Setting<Double>, _ choices: [Int], help: String) -> some View {
        let now = Int(app.settings[setting])
        return HStack(spacing: Metrics.gapWide) {
            Text(title)
            Spacer(minLength: Metrics.gap)
            Picker(title, selection: Binding(get: { now }, set: { app.settings.set(setting, Double($0)) })) {
                // A number set by hand in settings.json is a choice too.
                ForEach(Set(choices + [now]).sorted(), id: \.self) { Text(DiskNames.cleanAfter($0)).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize().help(help)
        }
    }

    private func include(_ on: Bool) {
        let others = app.uiState.strings(Repo.notCleanedKey).filter { $0 != repoId }
        let now = on ? others : others + [repoId]
        Task { await app.uiState.save(Repo.notCleanedKey, .array(now.map(JSONValue.string))) }
    }
}

/// What the Files footer says of cleaning by itself: the last clean, for a day or until the user opens the project's
/// Disk Usage tab.
@MainActor
enum AutoCleanNews {
    static let lasts: TimeInterval = 86400
    /// The UI state key with the clean the user saw last in each project: {project id: its time}.
    private static let seenKey = "disk.seenCleans"

    static func of(_ repoId: String, _ sizes: DiskSizes, app: AppModel, now: Date = Date()) -> AutoClean.Cleaned? {
        guard let cleaned = sizes.byItself[repoId]?.cleaned, now.timeIntervalSince(cleaned.at) < lasts else {
            return nil
        }
        return (seen(app)[repoId]?.number ?? 0) < cleaned.at.timeIntervalSince1970 ? cleaned : nil
    }

    static func saw(_ at: Date, of repoId: String, app: AppModel) {
        var all = seen(app)
        all[repoId] = .double(at.timeIntervalSince1970)
        app.uiState[seenKey] = .object(all)
    }

    private static func seen(_ app: AppModel) -> [String: JSONValue] {
        if case .object(let all)? = app.uiState[seenKey] { all } else { [:] }
    }
}

extension DiskNames {
    /// The footer's words for what Kelp cleaned by itself.
    static func cleanedByItself(_ cleaned: AutoClean.Cleaned, now: Date = Date()) -> String {
        String(localized: "Cleaned \(size(cleaned.bytes)) \(day(cleaned.at, now: now))")
    }

    /// The tab's line: why the last try failed, else what the last clean took and what stayed, else when to expect one.
    static func byItself(_ last: AutoClean?, now: Date = Date()) -> String {
        if let failed = last?.failed {
            return String(localized: "Couldn’t clean \(day(failed.at, now: now)): \(inSentence(failed.why))")
        }
        guard let cleaned = last?.cleaned else { return String(localized: "Kelp checks once a day.") }
        var what: [String] = []
        if cleaned.builds == 1 { what.append(String(localized: "1 build")) }
        if cleaned.builds > 1 { what.append(String(localized: "\(cleaned.builds) builds")) }
        if cleaned.scratch == 1 { what.append(String(localized: "1 chat’s scratch")) }
        if cleaned.scratch > 1 { what.append(String(localized: "\(cleaned.scratch) chats’ scratch")) }
        let went = cleanedByItself(cleaned, now: now) + ": " + what.joined(separator: ", ")
        var stayed: [String] = []
        if cleaned.inUse == 1 { stayed.append(String(localized: "1 build in use stayed.")) }
        if cleaned.inUse > 1 { stayed.append(String(localized: "\(cleaned.inUse) builds in use stayed.")) }
        if cleaned.kept > 0, let why = cleaned.why {
            stayed.append(String(localized: "Kept \(cleaned.kept): \(inSentence(why))"))
        }
        return stayed.isEmpty ? went : ([went + "."] + stayed).joined(separator: " ")
    }

    /// The day of a clean as the user would say it. The night belongs to the morning after it.
    static func day(_ at: Date, now: Date, calendar: Calendar = .current) -> String {
        let midnight = calendar.startOfDay(for: now), hours = at.timeIntervalSince(midnight) / 3600
        if hours >= -6, hours < 6, now.timeIntervalSince(midnight) >= 6 * 3600 {
            return String(localized: "last night")
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: at), to: midnight).day ?? 0
        let words = RelativeDateTimeFormatter()
        words.dateTimeStyle = .named
        return words.localizedString(from: DateComponents(day: -days))
    }

    /// A daemon's reason ("It is in use.") after a colon.
    private static func inSentence(_ why: String) -> String { why.prefix(1).lowercased() + why.dropFirst() }
}
