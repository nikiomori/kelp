import Core
import Foundation
import Integrations
import os

/// Works through the trees of tasks the user said OK to (`TaskTree`): it starts each task once what it builds on is
/// merged, sees its pull request through (`PRFollows`), and wakes Agents Overview's agent only for what takes judgement
/// (a task that is stuck, a pull request to look at, the end). In between no model runs. What that agent found right it
/// merges (`merge`), and the user merges the rest.
final class Trees: Sendable {
    static let every: TimeInterval = 15
    /// A stuck task is looked at less often: its own chat may finish it after all, once the user helped there.
    static let everyStuck: TimeInterval = 120

    private struct State {
        var next = Date.distantPast, looking = false
        /// Tasks whose agent is being started right now, as "tree/task": they have no chat yet.
        var starting: Set<String> = []
        /// When each stuck task was looked at last, by the same key, and when each server was tried ("ssh host").
        var stuck: [String: Date] = [:]
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    let hands: Hands
    let forges: Forges
    /// Takes the reading and the telling one at a time, so the window is never left with an older list.
    private let telling = NSLock()
    var store: Store { forges.store }

    init(_ forges: Forges, _ hands: Hands) { (self.forges, self.hands) = (forges, hands) }

    /// A change somebody made, looked at on the next tick: what an OK or an answer lets start doesn't wait.
    func change(_ id: String, _ edit: (inout TaskTree) throws -> Void) throws -> TaskTree {
        defer { soon() }
        return try save(id, edit)
    }
    /// Has the trees looked at on the next tick.
    func soon() { state.withLock { $0.next = .distantPast } }

    /// Every change of a tree goes through here, so the window hears of each.
    @discardableResult
    private func save(_ id: String, _ edit: (inout TaskTree) throws -> Void) throws -> TaskTree {
        var before: TaskTree?
        let after = try store.change(tree: id) { tree in
            before = tree
            try edit(&tree)
        }
        if after != before { told() }
        return after
    }

    /// Tells the window how the trees stand.
    func told() {
        telling.withLock {
            guard let trees = store.look("the task trees", { try $0.trees() }) else { return }
            forges.notify(TreesEvent(trees: trees))
        }
    }

    /// Runs on the ticker. With no tree at work it only reads the store.
    func tick(now: Date, following follows: PRFollows) {
        let due = state.withLock { state -> Bool in
            guard !state.looking, now >= state.next else { return false }
            (state.looking, state.next) = (true, now + Self.every)
            return true
        }
        guard due else { return }
        Task { [self] in
            // The oldest first, so a goal begun later doesn't take the places an earlier one waits for.
            for tree in (forges.store.look("the task trees", { try $0.trees() }) ?? []).reversed()
            where !tree.state.isOver {
                await look(tree.id, following: follows)
            }
            await merge(following: follows)
            state.withLock { $0.looking = false }
        }
    }

    /// Takes one tree as far as it goes now.
    func look(_ id: String, following follows: PRFollows) async {
        guard let tree = forges.store.look("the tree \(id)", { try $0.tree(id) }), !tree.state.isOver else { return }
        if tree.isBehind { leave(id) }
        let away = await away(in: tree, following: follows)
        for task in tree.tasks where host(of: task, in: tree).map(away.contains) != true && isDue(task, in: tree) {
            guard let edit = await found(task, in: tree, following: follows) else { continue }
            var next = task
            edit(&next)
            if next != task { move(task.id, in: id, seen: task, edit) }
        }
        await startNext(in: id)
    }

    /// Notes that the agent is through with a tree it was asked about and left it as it was. What waits for the user
    /// there goes on waiting while the agent turns to something else.
    private func leave(_ id: String) {
        let kept = store.look("Agents Overview's chat") { try $0.overviewSession() } ?? nil
        let chat = kept.map { hands.live[$0.id]?.snapshot ?? $0 }
        Log.store.attempt("noting that \(id) was left as it is") {
            try save(id) { if $0.isBehind, !$0.isPlanned(in: chat) { $0.changed = Date() } }
        }
    }

    private func isDue(_ task: TreeTask, in tree: TaskTree, now: Date = Date()) -> Bool {
        guard task.state == .stuck, task.chat != nil else { return task.isAtWork || task.state == .ready }
        return isDue("\(tree.id)/\(task.id)", now: now)
    }
    /// Whether it is time to try `key` again, which it then is not for `everyStuck`.
    func isDue(_ key: String, now: Date = Date()) -> Bool {
        state.withLock { state in
            guard now >= (state.stuck[key] ?? .distantPast) + Self.everyStuck else { return false }
            state.stuck[key] = now
            return true
        }
    }

    /// What became of a task at work, or nil when nothing did.
    private func found(
        _ task: TreeTask, in tree: TaskTree, following follows: PRFollows
    ) async -> (@Sendable (inout TreeTask) -> Void)? {
        guard let id = task.chat else {
            // Unless its agent is being started, Kelp ended between taking the task and starting it.
            guard !state.withLock({ $0.starting.contains("\(tree.id)/\(task.id)") }) else { return nil }
            return { $0.state = .planned }
        }
        switch task.seen(chat(id)) {
        case .nothing: return nil
        case .stuck(let why): return { ($0.state, $0.note) = (.stuck, why) }
        case .followed(let follow):
            guard let chat = chat(id) else { return nil }
            return await followed(task, in: tree, chat, follow, follows)
        case .landed:
            finish(task)
            return { ($0.state, $0.note) = (.merged, nil) }
        case .ended:
            let theirs = chat(id)?.id ?? id
            do {
                if let pr = try await follows.startUnlessMerged(theirs, byManager: hands.merges()) {
                    finish(task, pr)
                    return { ($0.state, $0.number, $0.note) = (.merged, pr.number, nil) }
                }
            } catch let error as RPCError {
                let why = task.lands == .main ? "Its agent ended, and its work isn't in main." : error.message
                return { ($0.state, $0.note) = (.stuck, why) }
            } catch {   // offline, signed out: the next look tries again
                Log.rpc.notice("following \(task.id): \(error)")
            }
            // Its number is noted now and not at the next look: the user may merge it at once, and then nothing else
            // says which one it was.
            guard let chat = chat(id), case .followed(let follow) = task.seen(chat) else { return nil }
            return await followed(task, in: tree, chat, follow, follows)
        case .unfollowed(let number):
            guard let repo = project(tree.project(of: task)) else { return nil }
            do {
                let pr = try await forges.offloads.run {
                    try GitHub.pullRequestView(cwd: repo.path, number: number).pr
                }
                switch pr.state {
                case "MERGED":
                    finish(task, pr)
                    return { ($0.state, $0.note) = (.merged, nil) }
                case "CLOSED": return { ($0.state, $0.note) = (.stuck, "#\(number) was closed without a merge.") }
                default: return { ($0.state, $0.note) = (.ready, nil) }   // the user ended the following: it's theirs
                }
            } catch {
                Log.rpc.notice("reading #\(number): \(error)")
                return nil
            }
        }
    }

    /// Starts what can start. The base is fetched first, so a task has what it builds on. Limit: while the user's
    /// own `main` has commits that aren't pushed, a task starts from there (`Git.startPoint`), without what was merged
    /// since.
    private func startNext(in id: String) async {
        guard let tree = forges.store.look("the tree \(id)", { try $0.tree(id) }) else { return }
        for (project, tasks) in Dictionary(grouping: placed(tree), by: tree.project) {
            await start(tasks, of: tree, in: project)
        }
    }
    private func start(_ tasks: [TreeTask], of tree: TaskTree, in project: String) async {
        let id = tree.id
        guard let repo = self.project(project) else {
            return tasks.forEach { task in
                move(task.id, in: id, seen: task) { ($0.state, $0.note) = (.stuck, "Its project isn't in Kelp.") }
            }
        }
        if let host = repo.host(forges.remotes)?.host {
            guard await reaches(host, asking: tasks.map(\.id), in: id) else { return }
        }
        do {
            let fetched = try await forges.offloads.run { [forges] in
                try Git.fetchQuietly(repo.path, remotes: forges.remotes)
            }
            // Offline, the next look tries again. Other trouble may be another remote's. When it's this project's own,
            // the agent can't push either, and the task says so.
            guard fetched.trouble != .offline else { return }
        } catch {
            return Log.rpc.notice("fetching for the tree \(id): \(error)")
        }
        for task in tasks {
            let key = "\(id)/\(task.id)"
            guard state.withLock({ $0.starting.insert(key).inserted }) else { continue }
            defer { state.withLock { _ = $0.starting.remove(key) } }
            // Taken in one write with the check, because the user may have taken the task out meanwhile.
            var taken = false
            Log.store.attempt("taking \(task.id)") {
                try save(id) { tree in
                    taken = tree.startable.contains(task)
                    if taken { tree.move(task.id) { $0.state = .working } }
                }
            }
            guard taken else { continue }
            do {
                let chat = try await forges.offloads.run { [hands] in try hands.start(repo, tree, task) }
                move(task.id, in: id) { ($0.chat, $0.worktreeId) = (chat.id, chat.worktreeId) }
            } catch {
                let why = (error as? RPCError)?.message ?? "\(error)"
                move(task.id, in: id) { ($0.state, $0.note) = (.stuck, "It couldn't start: \(why)") }
            }
        }
    }

    /// Saves where a task got to, and wakes the agent when that takes judgement.
    private func move(_ task: String, in id: String, seen: TreeTask? = nil, _ edit: @Sendable (inout TreeTask) -> Void)
    {
        var before: TaskTree?
        let after = Log.store.attempt("saving \(task)") {
            try save(id) { tree in
                before = tree
                tree.move(task, seen: seen, edit)
                if tree.state != .done, tree.news(since: before ?? tree) != nil { tree.asked = Date() }
            }
        }
        guard let before, let after else { return }
        if let looks = after.looks(since: before) { tell(looks, of: after) }
        guard let news = after.news(since: before) else { return }
        tell(news, of: after)
    }

    /// Gives the agent news of a tree. The tree itself keeps where everything stands, so news that doesn't arrive is
    /// lost and nothing else.
    func tell(_ news: String, of tree: TaskTree, _ pictures: [String]? = nil) {
        let block = ChildReports.block(from: "Task tree \(tree.id.prefix(8))", status: "news", news)
        let words = Self.first(pictures, block)
        Log.session.attempt("telling Agents Overview of \(tree.id)") { try hands.wake(words) }
    }

    /// Gives the agent the user's answer to a question of its as their own message, so it may act on it. While that
    /// can't be sent (it asks something itself), the answer comes as news, as does a no to connecting to a server.
    func tellAnswer(_ question: Int, of tree: TaskTree) {
        guard let question = tree.questions.first(where: { $0.id == question }), let said = question.said else {
            return
        }
        if question.connects == nil {
            let held = question.holds.isEmpty ? "" : "\(question.holds.map { "“\($0)”" }.joined(separator: ", ")) in "
            let about = "This answers “\(question.text)”, about \(held)the task tree \(tree.id.prefix(8))."
            do { return try hands.ask(Self.first(question.files, "\(said)\n\n\(about)")) } catch {
                Log.session.notice("sending the answer about \(tree.id): \(error)")
            }
        }
        guard question.connects == nil || said != TaskTree.connect else { return }
        tell("The user answered “\(question.text)”: \(said)", of: tree, question.files)
    }

    func project(_ id: String) -> Repo? { forges.store.look("the project \(id)", { try $0.repo(id) }) }

    /// A task's chat as it is now. A restart goes on in a new one, which knows the old one's id.
    func chat(_ id: String) -> Session? {
        if let live = hands.live[id]?.snapshot, live.status != .exited { return live }
        let all = forges.store.look("the chat \(id)") { try $0.sessions() } ?? []
        let kept = all.last { $0.status != .exited && $0.goes(by: id) } ?? all.first { $0.id == id }
        return kept.map { hands.live[$0.id]?.snapshot ?? $0 }
    }
}

extension TreeTask {
    /// What a task's chat says of it.
    enum Seen: Equatable {
        /// It works, asks something or waits for a limit.
        case nothing
        /// Its turn is over, so its pull request should be there.
        case ended
        case followed(PRFollow)
        /// Its work is in the base branch, and its agent is through.
        case landed
        /// It had a pull request, which nobody follows any more: merged, closed, or left to the user.
        case unfollowed(Int)
        case stuck(String)
    }
    mutating func follow(_ pr: Int, asks: Bool) {
        (state, number, note) = (asks ? .ready : .working, pr, nil)
    }
    func seen(_ chat: Session?) -> Seen {
        if landed != nil { return chat?.status.isAtWork == true ? .nothing : .landed }
        if let follow = chat?.follow { return .followed(follow) }
        if let number { return .unfollowed(number) }
        guard let chat else { return .stuck("Its chat is gone.") }
        guard chat.limitHit == nil, !chat.connectionLost else { return .nothing }   // it goes on there
        switch chat.status {
        case .idle, .working, .waiting: return .nothing
        case .done, .paused:
            // It hasn't begun what it was given last, or is only ending the turn before that.
            if let handed, chat.turnAt ?? .distantPast < handed { return .nothing }
            return isDrawn ? .stuck("Its agent ended without showing a draft.") : .ended
        case .error, .exited: return .stuck("Its agent stopped before it had a pull request.")
        }
    }
}
