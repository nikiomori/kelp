import Core
import DesignKit
import Foundation
import KelpKit

/// A clean on its way: what it takes, and how far it is.
struct DiskCleaning {
    /// The project's parts as they were when it started, and the paths it takes.
    let items: [RepoDiskUsage.Item], paths: Set<String>
    /// When the first of it went. What is in use is looked up before that, which takes about a second.
    private var began: ContinuousClock.Instant?
    /// What is gone, in the order it went.
    private var gone: [String] = []
    /// The part being deleted now, and its bytes deleted so far.
    private var current: (path: String, freed: Int)?

    init(_ items: [RepoDiskUsage.Item], taking paths: Set<String>) {
        (self.items, self.paths) = (items, paths)
    }

    /// Shorter than this, a clean couldn't be followed, so a quick one is shown over this long.
    static let atLeast: TimeInterval = 1
    /// What is left of `atLeast`.
    var unseen: TimeInterval {
        max(0, Self.atLeast - (began.map { $0.duration(to: .now) / .seconds(1) } ?? 0))
    }

    mutating func heard(_ event: DiskCleanEvent) {
        guard paths.contains(event.path), !gone.contains(event.path) else { return }
        if began == nil { began = .now }
        if event.gone { gone.append(event.path) }
        current = event.gone ? nil : (event.path, event.freed)
    }

    /// The bytes of the parts still there, when the pen has emptied `drawn` of the stripes (from 0 to 1): a part goes
    /// from the total when the pen has passed it.
    func left(at drawn: Double) -> Int {
        let all = Double(max(items.of(.rebuilds).bytes, 1)), close = 0.03   // the pen slows before it arrives
        var freed = 0, passed = 0
        for path in gone {
            passed += items.first { $0.path == path }?.bytes ?? 0
            if Double(passed) / all <= drawn + close { freed = passed }
        }
        return items.bytes - freed
    }

    /// How much of what rebuilds is gone, from 0 to 1: the share of the bar's stripes that is empty.
    var emptied: Double {
        let all = items.of(.rebuilds), now = all.first { $0.path == current?.path }
        let bytes = all.filter { gone.contains($0.path) }.bytes + min(current?.freed ?? 0, now?.bytes ?? 0)
        return Double(bytes) / Double(max(all.bytes, 1))
    }
}

extension DiskSizes {
    /// How long the footer says what a clean freed.
    private static let says: Duration = .seconds(3)

    /// Cleans `paths` in a project, which the footer shows as it goes, whoever asked. Returns what went and what
    /// stayed, or nil when it failed (the banner says why) or the project is being cleaned already.
    func clean(_ paths: [String], of repoId: String, app: AppModel) async -> RepoDiskClean.Result? {
        guard cleaning[repoId] == nil, let items = byRepo[repoId]?.items else { return nil }
        cleaning[repoId] = DiskCleaning(items, taking: Set(paths))
        freed[repoId] = nil
        defer { cleaning[repoId] = nil }
        guard let result = await app.call(RepoDiskClean(id: repoId, paths: paths)) else {
            measure(repoId, app: app, again: true)   // some of it may be gone
            return nil
        }
        // The reply can come before the last events are heard.
        for path in result.removed { heard(DiskCleanEvent(id: repoId, path: path, freed: 0, gone: true)) }
        await pause(.seconds(max(Motion.appear, cleaning[repoId]?.unseen ?? 0)))
        took(result.removed, of: repoId)
        let gone = items.filter { result.removed.contains($0.path) }
        if !gone.isEmpty { say(DiskNames.freed(gone), of: repoId) }
        return result
    }

    /// The footer's Clean: everything that is trash now. The footer says how it went, and a banner only what stayed.
    func cleanAll(_ repoId: String, app: AppModel) {
        let paths = byRepo[repoId]?.items.toClean.map(\.path) ?? []
        guard !paths.isEmpty else { return }
        Task {
            guard let result = await clean(paths, of: repoId, app: app), let why = DiskNames.kept(result) else {
                return
            }
            Banner.show(why, style: .error)
            measure(repoId, app: app, again: true)   // what stayed is in use, or not what it was
        }
    }

    func heard(_ event: DiskCleanEvent) { cleaning[event.id]?.heard(event) }

    private func say(_ words: String, of repoId: String) {
        let said = Said(words: words)
        freed[repoId] = said
        Task {
            await pause(Self.says)
            if freed[repoId] == said { freed[repoId] = nil }
        }
    }

    private func pause(_ time: Duration) async {
        _ = await Task { try await Task.sleep(for: time) }.result   // nobody cancels it
    }
}
