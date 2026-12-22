import Core
import DesignKit
import Foundation
import KelpKit
import Observation

/// How much disk each project takes, on this Mac or on a remote project's host, as last measured (`repo.diskUsage`).
/// The Files footer and the Disk Usage tab read it, and measure again when the number is missing or old, so measuring
/// happens only while one of them is on screen. The app has one of these, made with the Files built-in's contributions
/// and handed to both.
@MainActor @Observable
final class DiskSizes {
    struct Measured {
        var items: [RepoDiskUsage.Item]
        var at: Date
    }
    private(set) var byRepo: [String: Measured] = [:]
    private(set) var measuring: Set<String> = []
    /// Why the last measure failed, such as a host out of reach. The tab shows the reason, and the footer shows
    /// nothing.
    private(set) var failed: [String: String] = [:]
    /// The cleans on their way, and what the last one freed while the footer says so, by project.
    var cleaning: [String: DiskCleaning] = [:]
    var freed: [String: Said] = [:]
    /// What cleaning by itself last did, by project, once the project was measured.
    private(set) var byItself: [String: AutoClean] = [:]
    struct Said: Equatable {
        let words: String, id = UUID()
    }
    /// Counts the cleans that took something, so a measure from before one isn't taken for the project after it.
    private var cleans = 0
    /// A measure this recent is shown as it is, without measuring again.
    static let fresh: TimeInterval = 600

    func measure(_ repoId: String, app: AppModel, again: Bool = false) {
        let old = byRepo[repoId].map { -$0.at.timeIntervalSinceNow > Self.fresh } ?? true
        guard !measuring.contains(repoId), again || old else { return }
        measuring.insert(repoId)
        Task {
            let before = cleans
            let (items, error) = await app.tryCall(RepoDiskUsage(id: repoId))
            measuring.remove(repoId)
            guard cleans == before else { return measure(repoId, app: app, again: true) }
            if let items { byRepo[repoId] = Measured(items: items, at: Date()) }
            if let clean = await app.quiet(RepoAutoClean(id: repoId)) { byItself[repoId] = clean }
            failed[repoId] = error
        }
    }

    /// Kelp cleaned a project by itself: a project measured before is measured again.
    func heard(_ event: AutoCleanEvent, app: AppModel) {
        byItself[event.id] = event.clean
        cleans += 1
        if byRepo[event.id] != nil { measure(event.id, app: app, again: true) }
    }

    /// Takes the parts at `paths`, which a clean removed, out of the project's measure.
    func took(_ paths: [String], of repoId: String) {
        cleans += 1
        byRepo[repoId]?.items.removeAll { paths.contains($0.path) }
    }
}

/// The three kinds of space a project's parts are sorted into.
enum DiskGroup: CaseIterable {
    /// The next build makes it again, or it is a chat's scratch folder nobody touched for a week.
    case rebuilds
    /// Only the user knows whether it can go, as with other files git ignores, another worktree, or a chat's newer
    /// scratch folder.
    case check
    /// Kelp doesn't offer to remove it, as with Claude Code's chats or what git tracks.
    case leftAlone

    init(_ item: RepoDiskUsage.Item) {
        self = item.what.leftAlone ? .leftAlone : item.isTrash() ? .rebuilds : .check
    }

    var title: String {
        switch self {
        case .rebuilds: String(localized: "Safe to remove")
        case .check: String(localized: "Check first")
        case .leftAlone: String(localized: "Left alone")
        }
    }
}

extension [RepoDiskUsage.Item] {
    var bytes: Int { reduce(0) { $0 + $1.bytes } }
    func of(_ group: DiskGroup) -> [RepoDiskUsage.Item] { filter { DiskGroup($0) == group } }
    /// The parts that Clean would take now.
    var toClean: [RepoDiskUsage.Item] { filter { $0.cleans() } }
}

/// How a part is named and described: by its path in the project, else by what it is.
enum DiskNames {
    static func name(_ item: RepoDiskUsage.Item, root: String) -> String {
        switch item.what {
        case .chats: return String(localized: "Claude Code chats")
        case .files: return String(localized: "Project files")
        case .scratch:
            return String(localized: "Scratch: \(item.owner ?? (item.path as NSString).lastPathComponent)")
        // Outside the project the whole path says where it is. `/private/tmp` is the `/tmp` everyone types.
        case .build where item.owner != nil:
            return item.path.hasPrefix("/private/tmp/") ? String(item.path.dropFirst("/private".count)) : item.path
        case .build, .ignored, .worktree:
            // A build in another worktree is named with that worktree's name, as in `black-theme/.build`.
            let base = item.worktree.map { ($0 as NSString).deletingLastPathComponent } ?? root
            return Paths.relative(item.path, to: base) ?? (item.path as NSString).lastPathComponent
        }
    }

    static func detail(_ item: RepoDiskUsage.Item) -> String {
        let worktree = item.worktree.map { ($0 as NSString).lastPathComponent }
        let owner = item.owner.map { ($0 as NSString).lastPathComponent } ?? ""
        switch item.what {
        case .build where item.inUse == true: return String(localized: "A build in use")
        case .build where item.orphan == true:
            return String(localized: "A build for \(owner), a worktree that’s gone")
        case .build where item.owner != nil: return String(localized: "A build for \(owner)")
        case .build where item.path.contains("/DerivedData/"): return String(localized: "Xcode builds it again")
        case .build:
            return worktree.map { String(localized: "A build in worktree \($0)") }
                ?? String(localized: "The next build makes it again")
        case .ignored:
            return item.removable ? String(localized: "Ignored by git") : String(localized: "A worktree is inside it")
        case .scratch:
            guard item.removable else { return String(localized: "A worktree is inside it") }
            let ago = item.changed?.formatted(.relative(presentation: .named)) ?? ""
            return String(localized: "Claude Code’s temporary files, \(ago)")
        case .worktree:
            return item.removable
                ? String(localized: "Worktree with nothing uncommitted")
                : String(localized: "Worktree in use or with work")
        case .chats: return String(localized: "Claude Code’s own")
        case .files: return String(localized: "Tracked by git, with .git")
        }
    }

    static func size(_ bytes: Int) -> String { DesignKit.bytes(bytes, file: true) }

    /// Says whose disk the sizes are of: this Mac's, or for a remote project its host's disk (`host`), measured there.
    static func place(host: String?) -> String {
        host.map { String(localized: "on \($0)") } ?? String(localized: "on this Mac")
    }

    /// The tab's sentence under the total: how much rebuilds and how much needs a look, each only when there is some.
    static func summary(rebuilds: Int, check: Int) -> String {
        switch (rebuilds > 0, check > 0) {
        case (true, true):
            String(localized: "\(size(rebuilds)) can be rebuilt, \(size(check)) needs a look first.")
        case (true, false): String(localized: "\(size(rebuilds)) can be rebuilt.")
        case (false, true): String(localized: "Nothing that rebuilds by itself. \(size(check)) needs a look first.")
        case (false, false): String(localized: "Nothing that rebuilds by itself.")
        }
    }

    /// The footer's words after the size of a remote project, which Clean doesn't reach: how much of it the next build
    /// makes again, or else the host whose disk it is. On this Mac the size stands alone, or with Clean.
    static func foot(_ items: [RepoDiskUsage.Item], host: String?) -> String? {
        guard let host else { return nil }
        let rebuilds = items.of(.rebuilds).bytes
        return rebuilds > 0 ? String(localized: "\(size(rebuilds)) rebuilds") : place(host: host)
    }

    /// Says in the footer what a clean did. What went to the Trash still takes its space, so then it isn't "freed".
    static func freed(_ gone: [RepoDiskUsage.Item]) -> String {
        gone.allSatisfy { $0.what == .build }
            ? String(localized: "Freed \(size(gone.bytes))") : String(localized: "Cleaned \(size(gone.bytes))")
    }

    /// Says what happens to what Clean takes, as the footer's tooltip.
    static func cleaning(_ items: [RepoDiskUsage.Item]) -> String {
        let builds = items.count { $0.what == .build }, scratch = items.count - builds
        var said: [String] = []
        if builds == 1 { said.append(String(localized: "Delete 1 build that can be made again.")) }
        if builds > 1 { said.append(String(localized: "Delete \(builds) builds that can be made again.")) }
        if scratch == 1 { said.append(String(localized: "Move 1 chat’s temporary files to the Trash.")) }
        if scratch > 1 { said.append(String(localized: "Move \(scratch) chats’ temporary files to the Trash.")) }
        return said.joined(separator: " ")
    }

    /// Says that a clean left something, and why, or nil when all of it went.
    static func kept(_ result: RepoDiskClean.Result) -> String? {
        result.kept.values.first.map {
            String(localized: "Cleaned \(result.removed.count), kept \(result.kept.count): \($0)")
        }
    }

    /// The title of the button for the chosen parts. A host has no Trash, so there the parts are moved aside instead
    /// (`aside(on:)` says where, and `moved` says that they went). With nothing chosen the button is off and names only
    /// what it does, because "Move 0 Items" counts nothing.
    static func move(count: Int, host: String?) -> String {
        if count == 0 { return host == nil ? String(localized: "Move to Trash") : String(localized: "Move Aside") }
        if host != nil {
            return count == 1 ? String(localized: "Move 1 Item Aside") : String(localized: "Move \(count) Items Aside")
        }
        return count == 1
            ? String(localized: "Move 1 Item to Trash") : String(localized: "Move \(count) Items to Trash")
    }

    /// The title of the button when Clean takes everything chosen.
    static func clean(count: Int) -> String {
        count == 1 ? String(localized: "Clean 1 Item") : String(localized: "Clean \(count) Items")
    }

    /// Says what a clean did: the space freed by the builds it deleted, what went to the Trash, and how many builds
    /// stayed because they are in use.
    static func cleaned(_ gone: [RepoDiskUsage.Item], inUse: Int) -> String {
        let builds = gone.filter { $0.what == .build }, scratch = gone.filter { $0.what != .build }
        var said: [String] = []
        if !builds.isEmpty { said.append(String(localized: "Freed \(size(builds.bytes)).")) }
        if !scratch.isEmpty {
            let one = scratch.count == 1 ? name(scratch[0], root: "") : nil
            said.append(moved(one, count: scratch.count, size: size(scratch.bytes), host: nil))
        }
        if inUse == 1 { said.append(String(localized: "1 build in use stayed.")) }
        if inUse > 1 { said.append(String(localized: "\(inUse) builds in use stayed.")) }
        return said.joined(separator: " ")
    }

    /// The choices for cleaning by itself, after so many days unused or untouched.
    static func cleanAfter(_ days: Int) -> String {
        days == 0 ? String(localized: "Never") : String(localized: "\(days) days")
    }

    /// Says where a host's parts go and for how long, before they go, as the button's help.
    static func aside(on host: String) -> String {
        String(localized: "Into the project’s .git/kelp-trash on \(host), which keeps them a week.")
    }

    /// Says what went, where it went, and that the space isn't freed yet: the Trash holds it until it is emptied, and a
    /// host's .git/kelp-trash (the Files panel's trash there) holds it for a week. `what` is the part's name when only
    /// one went, or nil for several.
    static func moved(_ what: String?, count: Int, size: String, host: String?) -> String {
        if let host {
            guard let what else {
                return String(
                    localized: "Moved \(count) items aside on \(host) (\(size)): .git/kelp-trash keeps them a week.")
            }
            return String(localized: "Moved \(what) aside on \(host) (\(size)): .git/kelp-trash keeps it a week.")
        }
        guard let what else {
            return String(localized: "Moved \(count) items to the Trash (\(size)). Empty the Trash to free them.")
        }
        return String(localized: "Moved \(what) to the Trash (\(size)). Empty the Trash to free it.")
    }
}
