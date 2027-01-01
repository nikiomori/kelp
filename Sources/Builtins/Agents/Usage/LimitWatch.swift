import AppKit
import Core
import CoreUsage
import KelpKit
@preconcurrency import UserNotifications   // UserNotifications' types aren't marked Sendable

/// Follows the plan limits for as long as Kelp runs, from every reading the daemon pushes (`Contributions.pushed`).
/// It tracks each limit's pace and posts the notifications the limits call for: a level crossed, full before the
/// reset, unused near the reset, a reset that lets stopped agents go on, and a limit back after it passed the level.
/// The shell posts them (`Notifications.notifyUser`).
@MainActor
final class LimitWatch {
    private let app: AppModel
    var forecast = LimitForecast()   // the pace of each limit, from the readings pushed so far
    init(app: AppModel) { self.app = app }

    /// Returns the app's one LimitWatch.
    static func of(_ app: AppModel) -> LimitWatch { app.part { LimitWatch(app: app) } }

    /// The Plan Usage face of the Dock icon. It shows the fullest limit read in the last half hour, in orange from the
    /// warning level up.
    static func dockFace(_ app: AppModel) -> DockFace? {
        guard let fullest = app.latest(LimitsEvent.self)?.usage.fresh().map(\.limit.percent).max() else { return nil }
        return dockFace(fullest, warnAt: app.settings.usageAlertAt)
    }
    static func dockFace(_ percent: Double, warnAt: Int?) -> DockFace {
        .usage(percent: Int(percent.rounded()), high: warnAt.map { percent >= Double($0) } ?? false)
    }

    /// Handles each reading as it lands. The forecast records every one.
    func landed(_ pushed: any Pushed) {
        guard let limits = pushed as? LimitsEvent else { return }
        forecast.record(limits.usage)
        limitsChanged(limits.usage)
    }

    private var limitAlerts = LimitAlerts()
    private var forecastTold = Set<String>()   // limits already warned about, until they stop filling before the reset
    private func limitsChanged(_ usage: UsageGet.Result?) {
        guard let usage else { return }
        for alert in limitAlerts.update(usage, first: app.settings.usageAlertAt) {
            let name = app.catalog.name(alert.agent)
            let content = UNMutableNotificationContent()
            content.title = String(localized: "\(name) is at \(Int(alert.percent.rounded()))%")
            let limit = UsageView.label(alert.kind)   // "5 hours", not the key "session"
            content.body = alert.resets.map { String(localized: "\(limit) · resets \($0)") } ?? limit
            content.sound = alert.level >= 95 ? .default : nil
            Notifications.notifyUser(app, "limit-\(alert.agent)-\(alert.kind)-\(alert.level)", content)
        }
        forecastChanged(usage)
        resetsChanged(usage)
        backsChanged(usage)
    }

    /// Runs `then` once `date` has passed. The continuous clock counts time asleep, and a later wait for the same key
    /// replaces this one.
    private var waits: [String: Task<Void, Never>] = [:]
    private func wait(_ key: String, until date: Date, then: @escaping @MainActor (LimitWatch) -> Void) {
        waits[key]?.cancel()
        waits[key] = Task { [weak self] in
            do { try await Task.sleep(until: .now + .seconds(date.timeIntervalSinceNow), clock: .continuous) } catch {
                return
            }
            self?.waits[key] = nil
            if let self { then(self) }
        }
    }

    private var resets = LimitResets()
    private func resetsChanged(_ result: UsageGet.Result) {
        for agent in resets.update(result.fresh()) {
            guard let until = resets.full[agent]?.until else { continue }
            // A minute past the reset, because a turn that goes on by itself has started by then.
            wait("reset-" + agent, until: until.addingTimeInterval(60)) { $0.limitReset(agent) }
        }
    }

    private var backs = LimitsBack()
    private var continued: [String: Date] = [:]   // agent → the reset its Continue notification told
    private func backsChanged(_ result: UsageGet.Result) {
        for key in backs.update(result.fresh(), alertAt: app.settings.usageAlertAt) {
            guard let until = backs.highs[key]?.until else { continue }
            // After the Continue notification's minute, which tells this reset instead when it stopped agents.
            wait("back-" + key, until: until.addingTimeInterval(90)) { $0.limitBack(key) }
        }
    }

    /// Tells, without a sound, that a limit which passed the alert level has reset.
    private func limitBack(_ key: String) {
        guard let high = backs.end(key), app.settings.usageAlertAt != nil,
            !(continued[high.agent].map { abs($0.timeIntervalSince(high.until)) < 600 } ?? false)
        else { return }
        let words = LimitsBack.words(
            high, name: app.catalog.name(high.agent), credits: app.settings[SettingKeys.openRouterCredits])
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.body
        Notifications.notifyUser(app, "back-\(key)", content)
    }

    /// Called when a limit that stopped sessions resets. It posts a banner whose Continue tells those sessions to go
    /// on.
    private func limitReset(_ agent: String) {
        guard let full = resets.end(agent) else { return }
        let app = self.app
        let stopped = LimitResets.stopped(app.sessions, agent: agent, full).filter { !Mutes.isMuted($0, in: app) }
        guard !stopped.isEmpty else { return }
        continued[agent] = full.until
        let ids = stopped.map(\.id)
        let content = UNMutableNotificationContent()
        let name = app.catalog.name(agent)
        content.title = String(localized: "\(name): the limit has reset")
        content.body = String(
            localized: "Stopped at it: \(stopped.map(app.catalog.displayName).joined(separator: ", "))")
        content.sound = .default
        Notifications.notifyUser(app, "reset-\(agent)", content, goingOn: ids)
    }

    private func forecastChanged(_ result: UsageGet.Result) {
        guard app.settings.usageAlertAt != nil else { return }
        var read = Set<String>()
        for reading in result.fresh() {
            let agent = reading.agent, l = reading.limit, resetAt = reading.resetAt
            let key = LimitForecast.key(agent, l.kind), window = UsageGet.window(l.kind)
            read.insert(key)
            // A limit is warned about again only after its pace eases to 90 % at the reset, because a pace that
            // wobbles around full isn't news at each reading.
            if forecast.atReset(key, resetAt: resetAt, window: window).map({ $0 <= 90 }) ?? true {
                forecastTold.remove(key)
            }
            unusedNearReset(agent, l, resetAt: resetAt, window: window)
            guard let eta = forecast.warning(key, resetAt: resetAt, window: window) else { continue }
            guard forecastTold.insert(key).inserted else { continue }
            let name = app.catalog.name(agent)
            let content = UNMutableNotificationContent()
            let limit = UsageView.label(l.kind)   // "5 hours", not the key "session"
            content.title = String(localized: "\(name) · \(limit): full in \(LimitForecast.duration(eta))")
            content.body = String(localized: "At this pace it fills before it resets.")
            Notifications.notifyUser(app, "forecast-\(key)", content)
        }
        forecastTold.formIntersection(read)
    }

    /// Warns once per window about a weekly (or monthly) limit that resets within a day with over half of it left.
    /// What was told is kept across launches, because Kelp may quit and open again within that day.
    private func unusedNearReset(_ agent: String, _ limit: UsageGet.Limit, resetAt: Date?, window: TimeInterval?) {
        guard LimitForecast.unusedNearReset(percent: limit.percent, resetAt: resetAt, window: window), let resetAt
        else {
            return
        }
        let defaults = UserDefaults.standard, saved = "notifications.unusedTold",
            key = LimitForecast.key(agent, limit.kind)
        var told = defaults.dictionary(forKey: saved) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        guard (told[key].map { now - $0 > 86400 }) ?? true else { return }
        told[key] = now
        defaults.set(told.filter { now - $0.value <= 86400 }, forKey: saved)
        let name = app.catalog.name(agent)
        let content = UNMutableNotificationContent()
        content.title = String(
            localized: "\(name) · \(UsageView.label(limit.kind)): \(Int((100 - limit.percent).rounded()))% left")
        content.body = String(localized: "Resets \(ResetTime.shown(resetAt)). What isn’t used by then is lost.")
        Notifications.notifyUser(app, "unused-\(key)", content)
    }
}

extension SettingsStore {
    /// The percent of a plan limit at which Kelp alerts, or nil when alerts are off.
    var usageAlertAt: Int? { Int(self[SettingKeys.alertAt]) }
}
