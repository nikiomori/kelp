import AppKit
import Core
import DesignKit
import WorkbenchKit

/// The groups that closed by themselves: one with no tab and no agent stays a while (Settings › Appearance › Close
/// empty groups) after it was last on screen or lost its last tab, then goes.
extension WorkspaceActions {
    static let emptyKey = "workbench.emptySince"

    /// How long a group with nothing in it stays (Settings › Appearance › Close empty groups), or nil for Never.
    @_spi(Window) public var emptyFor: TimeInterval? {
        switch app.settings[SettingKeys.closeEmptyGroups] {
        case "never": nil
        case "hour": 3600
        case "week": 7 * 86400
        default: 86400
        }
    }

    /// When each empty group was last on screen or lost its last tab, by group id.
    var emptySince: [String: Double] {
        guard case .object(let all)? = app.uiState[Self.emptyKey] else { return [:] }
        return all.compactMapValues(\.number)
    }

    /// Called when the screen left a group. A group with nothing open stays as it was set up, for a while.
    func left(_ id: String) {
        if app.workbench.layouts[id].allTabs.isEmpty { emptied(id) }
        closeIdle()
    }

    /// Called when a group's last tab closed or its last chat moved out: the time it may stay empty starts now.
    func emptied(_ id: String, now: Date = Date()) {
        var since = emptySince.filter { id in app.worktree(id.key) != nil }
        since[id] = now.timeIntervalSince1970
        app.uiState[Self.emptyKey] = .object(since.mapValues(JSONValue.double))
    }

    /// When an empty group closes by itself, or nil when it doesn't: it has a tab or an agent, it's on screen, it's the
    /// branch of a chat still open (whose agent works in that folder from another screen), or it's the project's own
    /// screen, or its branch holds work of its own as far as the list knows. Until the saved tabs are read, every group
    /// looks empty, so nothing closes then either.
    @_spi(Window) public func closesAt(_ group: Worktree) -> Date? {
        guard let emptyFor, app.connected, app.uiState.loaded, !group.archived, !app.workbench.isOnScreen(group.id),
            app.workbench.layouts[group.id].allTabs.isEmpty,
            !app.sessions.contains(where: {
                $0.status != .exited && ($0.worktreeId == group.id || $0.id == SidebarTree.maker(group))
            }),
            let repo = app.repo(group.repoId), group.id != mainWorkspace(of: repo, among: app.workspaces(of: repo))?.id,
            group.path == repo.path
                || !WorkspaceActions.kept.contains(group.id)
                    && app.gitState.ownWork(group.id).map({ $0.commits + $0.files == 0 }) ?? true
        else { return nil }
        return (emptySince[group.id].map(Date.init(timeIntervalSince1970:)) ?? group.createdAt) + emptyFor
    }

    /// Closes the groups whose time ran out (`closesAt`). One on a branch with work of its own stays, since nothing of
    /// it may go unasked. On a visible list the row's sand runs out first (`Workbench.timeUp`), then the row goes.
    @_spi(Window) public func closeIdle(now: Date = Date()) {
        let due = app.worktrees.filter { closesAt($0).map { $0 <= now } == true }, going = Set(due.map(\.id))
        for group in due {
            // What was closed there goes to a group that stays, not to another one closing now.
            guard let repo = app.repo(group.repoId),
                let next = WorkspaceClosing.afterLastTab(
                    of: group, rows: app.workspaces(of: repo).filter { $0.id == group.id || !going.contains($0.id) },
                    repos: app.repos),
                WorkspaceActions.closing.insert(group.id).inserted
            else { continue }
            // Throws only when cancelled, and then the group stays.
            _ = Task { () async throws in
                defer {
                    WorkspaceActions.closing.remove(group.id)
                    app.workbench.timeUp.remove(group.id)
                }
                if group.path != repo.path {
                    // With work of its own, or none that can be told (its folder gone, its machine away), its
                    // countdown stops, and it isn't asked about again while Kelp runs.
                    guard let work = await work(on: group.id), !work.isAny else {
                        WorkspaceActions.kept.insert(group.id)
                        return
                    }
                }
                if !Motion.reduced, app.workbench.mainWindow?.isVisible == true {
                    app.workbench.timeUp.insert(group.id)
                    try await Task.sleep(for: .seconds(Motion.fold * 2))
                }
                guard closesAt(group) != nil, await app.workbench.keepClosedTabs(of: group, on: next),
                    closesAt(group) != nil   // and not shown or opened while its closed tabs moved
                else { return }
                _ = await app.quiet(WorktreeRemove(id: group.id))
            }
        }
    }
}

@MainActor private extension WorkspaceActions {
    /// The groups `closeIdle` is closing now, so a second call meanwhile leaves them alone.
    static var closing: Set<String> = []
    // Limit: kept until Kelp quits, so a branch merged meanwhile counts down again only after a restart.
    /// Branch groups found to hold work of their own: they never close by themselves.
    static var kept: Set<String> = []
}
