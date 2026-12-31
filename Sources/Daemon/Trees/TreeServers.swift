import Core
import Foundation
import GitKit

/// The servers that a goal's tasks are on. Kelp connects by itself only to one the user had connected today, and asks
/// before it connects to any other. While a server isn't connected, its tasks are left as they are: an agent goes on in
/// tmux there.
extension Trees {
    /// Attaches again to the agents of `tree` whose connection dropped, and returns the servers that can't be reached
    /// now.
    func away(in tree: TaskTree, following follows: PRFollows) async -> Set<String> {
        await dropAnswered(in: tree)
        let given = tree.tasks.filter { $0.chat != nil && !$0.state.isOver && $0.state != .planned }
        var away: Set<String> = []
        for (host, tasks) in Dictionary(grouping: given, by: { host(of: $0, in: tree) }) {
            guard let host else { continue }
            let lost = tasks.filter { $0.chat.flatMap(chat)?.connectionLost == true }
            // Asked once: after a Not Now, the user connects when they want to.
            let asks = lost.filter { $0.isAtWork && !tree.refused(host, for: $0.id) }.map(\.id)
            guard await reaches(host, asking: asks, in: tree.id) else {
                away.insert(host)
                continue
            }
            for task in lost { await attach(task) }
            if !lost.isEmpty { follows.readAgain() }
        }
        return away
    }

    private func attach(_ task: TreeTask) async {
        guard let chat = task.chat.flatMap(chat) else { return }
        do { try await forges.offloads.run { [hands] in try hands.attach(chat.id) } } catch {
            Log.session.notice("attaching to the agent of \(task.id): \(error)")   // the next look tries again
        }
    }

    /// Takes back the question about a server that was connected some other way.
    private func dropAnswered(in tree: TaskTree) async {
        for host in Set(tree.openQuestions.compactMap(\.connects)) where await isConnected(host) {
            Log.store.attempt("noting that \(host) is connected") { _ = try change(tree.id) { $0.connected(host) } }
        }
    }
    private func isConnected(_ host: String) async -> Bool {
        do { return try await forges.offloads.run { [forges] in forges.remotes.server(host).connection != nil } } catch
        {
            Log.session.notice("whether \(host) is connected: \(error)")
            return false
        }
    }

    /// Whether `host` is connected, or could be now. One that wasn't connected today has the user asked, and the tasks
    /// `held` wait for the answer. Nobody is asked when there are none.
    func reaches(_ host: String, asking held: [String], in id: String) async -> Bool {
        if await isConnected(host) { return true }
        if wasConnectedToday(host) {
            guard isDue("ssh \(host)") else { return false }
            do {
                try await forges.offloads.run { [forges] in try forges.remotes.server(host).connect() }
                return true
            } catch {
                // Without a network the next try is in two minutes. Anything else, such as a key that needs its
                // passphrase, takes the user.
                guard !isOffline(error, host) else { return false }
            }
        }
        guard !held.isEmpty else { return false }
        Log.store.attempt("asking to connect to \(host)") {
            _ = try change(id) { try $0.askToConnect(host, for: held) }
        }
        return false
    }

    private func isOffline(_ error: Error, _ host: String) -> Bool { Git.isOffline(error.rpcMessage, host: host) }

    /// Whether the user had `host` connected today: a chat or a terminal began there, or an agent there a turn.
    private func wasConnectedToday(_ host: String) -> Bool {
        store.look("the chats on \(host)") { store in
            let projects = Set(try store.repos().filter { $0.host(forges.remotes)?.host == host }.map(\.id))
            let places = Set(try store.worktrees().filter { projects.contains($0.repoId) }.map(\.id))
            return try store.sessions().contains {
                $0.worktreeId.map(places.contains) == true
                    && Calendar.current.isDateInToday(max($0.createdAt, $0.turnAt ?? .distantPast))
            }
        } ?? false
    }

    /// Connects to the server that the answer `words` lets Kelp connect to. It throws ssh's own reason when it can't,
    /// and the question stays.
    func connect(_ question: Int, _ words: String, in id: String) throws {
        guard words == TaskTree.connect,
            let host = try store.tree(id)?.questions.first(where: { $0.id == question })?.connects
        else { return }
        let server = forges.remotes.server(host)
        if server.connection == nil { try server.connect() }
    }
}

extension TaskTree {
    /// Whether the user said no to connecting to `host` for a task.
    fileprivate func refused(_ host: String, for task: String) -> Bool {
        questions.contains {
            $0.connects == host && $0.holds.contains(task) && $0.answer.map { $0 != Self.connect } == true
        }
    }
}

extension Remotes {
    /// A server itself, whichever project is on it.
    fileprivate func server(_ name: String) -> RemoteHost { host(name, path: "~") }
}
