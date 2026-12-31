import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// Pause at the top of the manager's conversation while tasks run, which holds every goal, and Go On.
struct ManagerPause: View {
    let app: AppModel
    /// The goals that run or are held.
    private var live: [TaskTree] { app.trees.filter { [.running, .paused].contains($0.state) } }

    var body: some View {
        if !live.isEmpty {
            let isPaused = Self.isPaused(app)
            Button(isPaused ? String(localized: "Go On") : String(localized: "Pause")) {
                turn(isPaused ? .running : .paused)
            }
        }
    }

    static func isPaused(_ app: AppModel) -> Bool {
        let live = app.trees.filter { [.running, .paused].contains($0.state) }
        return !live.isEmpty && !live.contains { $0.state == .running }
    }

    private func turn(_ state: TaskTree.State) {
        let (app, trees) = (app, live)
        Task {
            for tree in trees where tree.state != state {
                guard await app.call(TreeTurn(id: tree.id, state: state)) != nil else { return }
            }
        }
    }
}

/// Stop… in the menu of a goal's row, wherever that stands.
struct StopGoal: View {
    let tree: TaskTree, app: AppModel
    var body: some View {
        Button(String(localized: "Stop…")) { [tree, app] in
            Task {
                guard
                    await confirm(
                        String(localized: "Stop “\(tree.name)”?"),
                        detail: String(localized: "No more of its tasks start. The chats at work go on."),
                        action: String(localized: "Stop"), destructive: true)
                else { return }
                await app.call(TreeTurn(id: tree.id, state: .stopped))
            }
        }
    }
}
