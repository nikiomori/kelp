import Core
import Foundation

/// How the tasks share the machines: the places are counted over every goal, and this Mac's load decides whether one
/// more starts. An agent at work is never stopped for it.
extension Trees {
    /// The tasks of `tree` to start now, in their order, as long as there are places.
    func placed(_ tree: TaskTree) -> [TreeTask] {
        let can = tree.startable
        guard !can.isEmpty else { return [] }
        let trees = open()
        var free: [String?: Int] = [:]
        return can.filter { task in
            let host = host(of: task, in: tree), left = free[host] ?? places(on: host, in: trees).free
            free[host] = left - 1
            return left > 0
        }
    }

    /// This Mac's places, and those of each server that has tasks at work or waiting.
    func places() -> [AgentPlaces] {
        let trees = open()
        let hosts = Set(trees.flatMap { tree in tree.tasks.compactMap { host(of: $0, in: tree) } })
        return [places(on: nil, in: trees)]
            + hosts.sorted().map { places(on: $0, in: trees) }.filter { $0.working + $0.waiting > 0 }
    }

    /// Limit: a server's load isn't read, so three at once is all that holds its tasks back.
    private func places(on host: String?, in trees: [TaskTree]) -> AgentPlaces {
        var places = AgentPlaces(host: host, most: 3)
        if host == nil { (places.most, places.isBusy) = hands.mac() }
        for tree in trees {
            places.working += tree.tasks.count { takesPlace($0) && self.host(of: $0, in: tree) == host }
            places.waiting += tree.startable.count { self.host(of: $0, in: tree) == host }
        }
        return places
    }

    /// Whether a task's agent is at work. One that asks the user something, waits for a limit or rests while the
    /// checks of its pull request run leaves its place to another.
    private func takesPlace(_ task: TreeTask) -> Bool {
        guard task.state == .working else { return false }
        guard let id = task.chat else { return true }   // it is being started
        guard let chat = chat(id), chat.limitHit == nil else { return false }
        return chat.status == .working || chat.status == .idle || chat.connectionLost   // it goes on there
    }

    private func open() -> [TaskTree] {
        (store.look("the task trees") { try $0.trees() } ?? []).filter { !$0.state.isOver }
    }
    func host(of task: TreeTask, in tree: TaskTree) -> String? {
        project(tree.project(of: task))?.host(forges.remotes)?.host
    }
}

extension Trees {
    /// The places, read again while Agents Overview's page of helpers is on screen: a Mac gets busy without an event.
    var placesTopic: Watches.Topic {
        Watches.Topic { [self] _ in (Watches.line(AgentPlacesEvent(places: places())), 5) }
    }
}
