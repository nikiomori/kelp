import Core
import Foundation
import Integrations
import os

/// Sees chats' pull requests through to their merge (`PRFollow`). It runs here in the daemon, because Kelp's window can
/// be closed, and asks GitHub itself, so waiting costs no tokens. It never merges: the user does (`GitHubPRMerge`),
/// or the tasks' manager has it done (`Trees.merge`).
/// Those the user sent in together go in by themselves (`joints`).
final class PRFollows: Sendable {
    /// What it needs of the sessions.
    struct Chats: Sendable {
        let live: SessionTable
        /// Changes a chat's record, running or not (`Sessions.edit`).
        let edit: @Sendable (String, @escaping @Sendable (inout Session) -> Void) throws -> Void
        /// Gives a chat something to do once it's at its prompt, waking a paused one (`Sessions.hand`).
        let hand: @Sendable (String, String) -> Void
        /// Tells the phone that a chat needs the user.
        let asks: @Sendable (Session) -> Void
    }
    static let every: TimeInterval = 30

    private struct State {
        /// The chats followed, or nil to read them from the store.
        var ids: Set<String>?
        var next = Date.distantPast, looking = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let forges: Forges, chats: Chats
    let joints: JointMerges
    /// The trees of tasks, whose pull requests are seen through here.
    let trees: Trees
    /// What Agents Overview's agent tells and suggests by itself.
    let news: OverviewNews
    /// Renders a prompt of the project's (`RecipeRender`): a workspace, its name and its values.
    private let recipe: @Sendable (String, String, [String: String]) throws -> String

    init(_ forges: Forges, _ sessions: Sessions, _ workspaces: Workspaces, joints: JointMerges) {
        (self.forges, self.joints) = (forges, joints)
        trees = Trees(forges, sessions, workspaces)
        news = OverviewNews(
            trees,
            talks: { [weak sessions] in sessions.map { $0.settings[SettingKeys.overviewTalk] != "off" } == true },
            look: { try OverviewNews.look($0, forges) })
        chats = Chats(
            live: sessions.live, edit: { try sessions.edit($0, $1) }, hand: { sessions.hand($1, to: $0) },
            asks: { sessions.events.phoneHeard($0) })
        recipe = { try RecipeRender(id: $0, name: $1, vars: $2).handle(workspaces) }
    }

    /// Runs on the ticker. With no tree at work and nothing followed or going in it does nothing.
    func tick(now: Date = Date()) {
        joints.tick(now: now, handing: self)
        trees.tick(now: now, following: self)
        news.tick(now: now)
        if state.withLock({ $0.ids == nil }) {
            let kept = Log.store.attempt("reading the followed pull requests") {
                try forges.store.sessions().filter { $0.follow != nil && $0.status != .exited }.map(\.id)
            }
            state.withLock { $0.ids = $0.ids ?? Set(kept ?? []) }
        }
        let due = state.withLock { state -> Bool in
            guard state.ids?.isEmpty == false, !state.looking, now >= state.next else { return false }
            state.looking = true
            state.next = now.addingTimeInterval(Self.every)
            return true
        }
        guard due else { return }
        Task { [self] in
            for id in state.withLock({ $0.ids ?? [] }) { await look(id) }
            state.withLock { $0.looking = false }
        }
    }

    /// Has the followed chats read anew, because one that was gone is back.
    func readAgain() { state.withLock { $0.ids = nil } }

    /// Reads one chat's pull request and does what it takes.
    func look(_ id: String, now: Date = Date()) async {
        guard let chat = record(id), chat.status != .exited, var follow = chat.follow,
            let place = Log.session.attempt("finding the folder of \(id)", { try place(of: chat) })
        else {   // ended; a restart gave its following to the chat that goes on, which the store knows
            state.withLock { $0.ids = nil }
            return
        }
        let before = follow
        let view: GitHub.PRView
        do {
            view = try await forges.offloads.run { [follow] in
                try GitHub.pullRequestView(cwd: place.path, number: follow.number)
            }
        } catch {   // offline, signed out: the next look tries again
            Log.rpc.notice("reading followed #\(follow.number): \(error)")
            return
        }
        // One stopped at its plan's limit can take nothing, as one at work.
        let status = chat.limitHit == nil ? chat.status : .waiting
        let step = follow.take(view, chat: status, stopped: chat.statusAt, now: now)
        if step == .end { return stop(id) }
        var text: String?
        if step != .nothing {
            do { text = try await task(step, &follow, in: place, of: chat) } catch {
                Log.rpc.notice("reading what broke on #\(follow.number): \(error)")
                return   // not given, so not counted: the next look tries again
            }
        }
        guard follow != before else { return }
        let asks = follow.asks && follow.state != before.state
        guard keep(follow, over: before, on: id, news: asks) else { return }
        if let text { chats.hand(id, TaskTold.followStart + text) }
        if asks, let now = record(id) { chats.asks(now) }
    }

    /// Starts following the pull request of the chat's branch, which the manager merges or the user.
    func start(_ id: String, byManager: Bool = false) async throws {
        guard let chat = record(id), chat.isAgent, chat.status != .exited, chat.role != .overview else {
            throw RPCError.invalidParams("Only an agent's chat can see its pull request through.")
        }
        let place = try place(of: chat), forges = forges
        let (pr, base) = try await forges.offloads.run { () -> (GitHub.PullRequest?, String) in
            let found = try Self.pullRequest(of: place, forges)
            return (found, try forges.store.repo(place.repoId)?.baseBranch ?? "main")
        }
        guard let pr, pr.state == "OPEN" else {
            throw RPCError.invalidParams("“\(chat.displayTitle)” has no open pull request to follow.")
        }
        guard !pr.isDraft else {
            throw RPCError.invalidParams("#\(pr.number) is a draft: mark it ready for review first.")
        }
        let others = try forges.store.sessions().filter { $0.id != id && $0.status != .exited }
        if let other = others.first(where: { $0.follow?.url == pr.url }) {
            throw RPCError.invalidParams("“\(other.displayTitle)” already sees #\(pr.number) through.")
        }
        let project = try forges.store.repo(place.repoId)?.name ?? ""
        var follow = PRFollow(number: pr.number, title: pr.title, url: pr.url, base: base, project: project)
        (follow.passed, follow.head, follow.byManager) = (pr.checks.passed, pr.headRefOid, byManager ? true : nil)
        follow.checks = pr.checks.passed + pr.checks.failed + pr.checks.pending
        try chats.edit(id) { [follow] in $0.follow = follow }
        state.withLock { $0.ids = ($0.ids ?? []).union([id]) }
        await look(id)
    }

    /// Follows the chat's pull request, or gives the one that was merged before anybody followed it.
    func startUnlessMerged(_ id: String, byManager: Bool = false) async throws -> GitHub.PullRequest? {
        do {
            try await start(id, byManager: byManager)
            return nil
        } catch let refused as RPCError {
            guard let pr = try await merged(by: id) else { throw refused }
            return pr
        }
    }

    /// A pull request from before the chat's folder was made is other work's, on a branch of the same name.
    private func merged(by id: String) async throws -> GitHub.PullRequest? {
        guard let chat = record(id) else { return nil }
        let place = try place(of: chat)
        let found = try await forges.offloads.run { [forges] in try Self.pullRequest(of: place, forges) }
        guard let found, found.state == "MERGED", let made = found.createdAt.flatMap(CIRuns.date),
            made >= place.createdAt.addingTimeInterval(-60)   // GitHub's clock isn't the Mac's
        else { return nil }
        return found
    }

    /// The pull request of the branch checked out in `place`. Where there is no GitHub to ask it is refused, so nobody
    /// takes that for a lost connection and waits for it.
    private static func pullRequest(of place: Worktree, _ forges: Forges) throws -> GitHub.PullRequest? {
        guard forges.forge(place.path) == .github else {
            throw RPCError.invalidParams("Kelp follows pull requests on GitHub only.")
        }
        do {
            return try GitHub.pullRequest(cwd: place.path, branch: forges.checkedOut(place))
        } catch let error as ForgeError where error.hasNoGitHub { throw RPCError.invalidParams(error.description) }
    }

    /// Leaves the merge to the manager, or to the user, who is asked for it then.
    func give(_ id: String, toManager: Bool) {
        guard let was = record(id), let follow = was.follow, (follow.byManager ?? false) != toManager else { return }
        Log.session.attempt("changing who merges the pull request of \(id)") {
            try chats.edit(id) {
                $0.follow?.byManager = toManager ? true : nil
                if !toManager, $0.followAsks { $0.unread = true }
            }
        }
        if let now = record(id), now.followAsks, !was.followAsks { chats.asks(now) }
    }

    func stop(_ id: String) {
        state.withLock { _ = $0.ids?.remove(id) }
        Log.session.attempt("ending the following of \(id)") { try chats.edit(id) { $0.follow = nil } }
        trees.soon()   // the pull request may be merged, and then what was built on it starts
    }

    private func record(_ id: String) -> Session? {
        chats.live[id]?.snapshot ?? forges.store.look("the followed chat \(id)") { try $0.session(id) }
    }

    /// The folder the chat's branch is in: its own, or its workspace's.
    private func place(of chat: Session) throws -> Worktree {
        guard let id = chat.branchFolder != nil ? chat.branchKey : chat.worktreeId else {
            throw RPCError.invalidParams("“\(chat.displayTitle)” works in no project.")
        }
        return try forges.store.gitPlace(named: id)
    }

    /// Saves what the look found, unless the user stopped the following, or began it anew, meanwhile.
    private func keep(_ follow: PRFollow, over before: PRFollow, on id: String, news: Bool) -> Bool {
        let kept = OSAllocatedUnfairLock(initialState: false)
        Log.session.attempt("saving the following of \(id)") {
            try chats.edit(id) { session in
                guard session.follow?.id == before.id else { return }
                let byManager = session.follow?.byManager   // changed meanwhile (`give`)
                session.follow = follow
                session.follow?.byManager = byManager
                if news { session.unread = true }
                kept.withLock { $0 = true }
            }
        }
        return kept.withLock(\.self)
    }

    /// The prompt that gives the chat what stands in the way. A log is framed as someone else's words (`Recipes`).
    private func task(
        _ step: PRFollow.Step, _ follow: inout PRFollow, in place: Worktree, of chat: Session
    ) async throws -> String {
        let workspace = chat.worktreeId ?? place.id, recipe = recipe, number = follow.number
        if step == .giveConflict {
            let vars = ["base": follow.base]
            return try await forges.offloads.run { try recipe(workspace, "mergeBase", vars) }
        }
        let (name, text) = try await forges.offloads.run { () -> (String, String) in
            guard let check = try GitHub.checks(cwd: place.path, pr: number).first(where: { $0.bucket == "fail" })
            else { throw RPCError.invalidParams("no check of #\(number) reads as failed yet") }
            let log = check.runId.flatMap { run in
                Log.rpc.attempt("reading the failed log of #\(number)") {
                    try CIRuns.report(cwd: place.path, run: run, attempt: nil).forAgent
                }
            }
            return (check.name, try recipe(workspace, "fixCI", ["check": check.name, "error": log ?? check.link]))
        }
        follow.what = name
        return text
    }
}

extension SessionFollow: AsyncHandled {
    var fence: Fence { Fence(actsOn: id) }
    func handle(_ follows: PRFollows) async throws -> Done {
        if on { try await follows.start(id) } else { follows.stop(id) }
        return Done()
    }
}

extension Methods {
    static let followMethods: [any Answered.Type] = [SessionFollow.self]
}
