import Agents
import Core
import Foundation
import Observation

/// The agents a card offers to update, and how far each one is. They update one after another, because two npm installs
/// at once can leave each other half done.
@MainActor
@Observable
final class UpdateOffer {
    struct Row: Identifiable, Equatable {
        /// `command` is the agent's own update command, and `program` the binary that says its version.
        let id: String, name: String, program: String, command: String
        let from: String, to: String
        var state = State.offered
    }
    enum State: Equatable { case offered, waiting, updating, updated, failed }

    private(set) var rows: [Row]
    /// Updates one agent, and returns whether it is the newer version now.
    @ObservationIgnored private let run: @MainActor (Row) async -> Bool
    /// Runs each time an agent's update ended.
    @ObservationIgnored var ended: (@MainActor (Row) -> Void)?
    @ObservationIgnored private var running = false

    init(_ rows: [Row], run: @escaping @MainActor (Row) async -> Bool) {
        self.rows = rows
        self.run = run
    }

    /// Whether every agent is updated, so the card has nothing left to say.
    var finished: Bool { rows.allSatisfy { $0.state == .updated } }
    var offered: [Row] { rows.filter { $0.state == .offered } }

    /// Updates the agents in `ids` that are still offered, after those already waiting.
    func update(_ ids: [String]) {
        for index in rows.indices where rows[index].state == .offered && ids.contains(rows[index].id) {
            rows[index].state = .waiting
        }
        guard !running else { return }
        running = true
        Task {
            while let row = rows.first(where: { $0.state == .waiting }) {
                set(row.id, .updating)
                set(row.id, await run(row) ? .updated : .failed)
                if let row = rows.first(where: { $0.id == row.id }) { ended?(row) }
            }
            running = false
        }
    }

    /// Takes an agent off the card, once its update goes on elsewhere (a terminal tab).
    func remove(_ id: String) { rows.removeAll { $0.id == id } }

    private func set(_ id: String, _ state: State) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].state = state
    }

    /// The command that updates an agent, nil when it updates itself. Claude Code has one and still does.
    /// Limit: a Claude Code from Homebrew doesn't, and only Settings says it has an update.
    private static func command(_ agent: AgentManifest) -> String? {
        agent.id == Session.claudeAgent ? nil : agent.update
    }

    /// Whether both versions of every agent that could be offered were read. One that was slow to answer, or whose page
    /// didn't load, may have an update nobody hears of.
    static func complete(_ versions: [AgentsVersions.Item], agents: [AgentManifest]) -> Bool {
        agents.allSatisfy { agent in
            guard command(agent) != nil, agent.npm != nil || agent.newestAt != nil,
                let item = versions.first(where: { $0.id == agent.id })
            else { return true }
            return item.version != nil && item.latest != nil
        }
    }

    /// The agents to offer: those with a newer version than the one here that the user hasn't closed a card on (`seen`,
    /// agent to version), in the catalog's order.
    static func rows(
        _ versions: [AgentsVersions.Item], agents: [AgentManifest], seen: [String: String]
    ) -> [Row] {
        agents.compactMap { agent in
            guard let command = command(agent),
                let item = versions.first(where: { $0.id == agent.id }), let from = item.version, let to = item.latest,
                AgentsSettings.offer((from, to)) == .update, seen[agent.id] != to
            else { return nil }
            return Row(id: agent.id, name: agent.name, program: agent.command, command: command, from: from, to: to)
        }
    }
}
