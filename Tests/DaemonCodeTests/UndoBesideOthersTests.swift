import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

private let agent = AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")

/// The chats in one folder, "mine" and "other", and a terminal, with what each does there, a step at a time.
private struct Beside {
    let w: World, folder: Worktree
    var ids: [String: String] = [:], elsewhere: Worktree?

    init(_ w: World) async throws {
        self.w = w
        folder = try await firstWorkspace(w)
        try FileManager.default.createDirectory(atPath: folder.path + "/below", withIntermediateDirectories: true)
    }

    /// "other writes": who, and what they do.
    mutating func take(_ step: String) async throws {
        let words = step.components(separatedBy: " "), who = words[0], what = words[1...].joined(separator: " ")
        if what.hasSuffix("elsewhere"), elsewhere == nil { elsewhere = try await workspace(w, "elsewhere") }
        let place = what == "writes elsewhere" ? try #require(elsewhere) : folder
        let cwd = place.path + (what == "writes below" ? "/below" : "")
        if ids[who] == nil {
            let terminal = SessionCreate(cwd: cwd, worktreeId: place.id)
            let chat = SessionCreate(cwd: cwd, worktreeId: place.id, agent: agent.id)
            ids[who] = try await w.c.call(who == "terminal" ? terminal : chat).id
        }
        let id = try #require(ids[who])
        func live() throws -> LiveSession { try #require(w.d.sessions.existing(id)) }
        func settled() async throws {
            await saved(w, id)
            try await live().turnWorkDone()
        }
        func begin() async throws {
            try live().hook(.working)
            try await settled()
        }
        func save(_ file: String? = nil) throws {
            try UUID().uuidString.write(toFile: "\(cwd)/\(file ?? who).txt", atomically: true, encoding: .utf8)
        }
        func stop(_ tasks: [JSONValue] = [], serving: Set<String> = [], asks: Bool = false) async throws {
            _ = try live().stop(tasks, goal: nil, serving: serving, asks: asks)
            try await settled()
        }
        func runs(_ manifest: AgentManifest) throws {
            let took = try live().turn(into: manifest) {
                var next = $0
                next.agent = manifest.id
                return next
            }
            #expect(took)
        }
        func undo(_ turn: SessionTurns.Mark?) async throws {
            let turn = try #require(turn).id, plan = try await w.c.call(SessionTurnUndo(id: id, turn: turn))
            _ = try await w.c.call(SessionTurnUndo(id: id, turn: turn, apply: true, state: plan.state))
        }
        switch what {
        case "opens": break
        case "begins": try await begin()
        case "saves": try save()
        case "stops", "ends its server":
            if what != "stops" { try await begin() }
            try await stop()
        case "reads":
            try await begin()
            try await stop()
        case "writes", "writes below", "writes elsewhere", "writes ours":
            try await begin()
            try save(what == "writes ours" ? "ours" : nil)
            try await stop()
        case "writes unseen":   // git couldn't take its snapshot
            try await take("\(who) writes")
            try await take("\(who) loses its last snapshot")
        case "leaves a server":
            try await begin()
            try await stop([.object(["type": "shell", "command": "npm run dev"])], serving: ["npm run dev"])
        case "asks beside its agents":
            try await begin()
            try await stop([.object(["type": "subagent"])], asks: true)
        case "asks for trust":   // a question at its start, before any message
            try live().overrideStatus(.waiting)
            try await settled()
        case "begins on a busy Mac":   // its snapshot is still to be taken
            try live().turnWork.suspend()
            try live().hook(.working)
            #expect(try await waitFor(10) { try live().turnStarted != nil })
        case "gets its snapshot":
            try live().turnWork.resume()
            try await settled()
            try await stop()
        case "undoes its last": try await undo(w.d.store.turns(session: id).first)
        case "undoes all": try await undo(w.d.store.turns(session: id).last)
        case "starts an agent":   // typed at the prompt; one that comes later ends the agent's turn
            #expect(try await waitFor { try live().state.withLock { $0.promptReady } })
            try runs(agent)
        case "quits its agent": try runs(w.d.sessions.setup.manifest(Session.shellAgent, command: nil))
        case "moves elsewhere": _ = try live().update { [elsewhere] in $0.workDir = elsewhere?.path }
        case "goes over an update": try live().adopted(modes: "", bytes: 0)
        case "closes": _ = try await w.c.call(SessionHold(id: id))
        case "sleeps": try w.d.sessions.pauseSessions(of: folder.id)
        case "ends":
            _ = try await w.c.call(SessionKill(id: id))
            #expect(try await waitFor(10) { try w.d.store.session(id)?.status == .exited })
        case "starts again": ids[who] = try await w.c.call(SessionRestart(id: id)).id
        case "loses its trail": try FileManager.default.removeItem(at: try live().trail.url)
        case "loses its last snapshot": try w.d.store.delete(try #require(try w.d.store.turns(session: id).first))
        default: Issue.record("no such step: \(step)")
        }
    }
}

/// A turn is undone unless another chat in its folder may have changed something since it began. Whether that one is
/// open, at rest, paused or closed says nothing: what it did since then counts, and what can't be told counts too.
@Test(arguments: [
    // It did nothing since, whatever it did before
    ("mine writes, other opens", "mine", true),
    ("other opens, mine writes, other closes", "mine", true),
    ("other opens, mine writes, other ends", "mine", true),
    ("mine writes, other asks for trust", "mine", true),
    ("other writes, mine writes", "mine", true),
    ("other writes, mine writes, other sleeps", "mine", true),
    ("other writes, mine writes, other ends", "mine", true),
    ("other writes, mine writes, other goes over an update", "mine", true),
    ("other writes, other starts again, mine writes, other ends", "mine", true),
    ("other leaves a server, other ends its server, mine writes", "mine", true),
    ("other leaves a server, other ends, mine writes", "mine", true),
    // It worked, and nothing it changed is here
    ("mine writes, other reads", "mine", true),
    ("mine writes, other reads, mine writes, other reads", "mine", true),
    ("mine writes, other reads, other ends", "mine", true),
    ("other begins, mine begins, other stops, mine saves, mine stops", "mine", true),
    ("mine writes, other writes elsewhere, other loses its last snapshot", "mine", true),
    ("other writes, mine writes, other moves elsewhere, other writes elsewhere", "mine", true),
    ("mine writes, other writes, other undoes its last", "mine", true),
    // What runs in a terminal is the user's own, but for an agent they typed there
    ("mine writes, terminal begins, terminal stops", "mine", true),
    ("mine writes, terminal begins, terminal stops, terminal starts an agent", "mine", true),
    ("terminal starts an agent, terminal writes, terminal quits its agent, mine writes, terminal begins", "mine", true),
    ("mine writes, terminal starts an agent, terminal writes, terminal quits its agent", "mine", false),
    ("mine writes, terminal starts an agent, terminal writes unseen, terminal quits its agent", "mine", false),
    ("terminal starts an agent, terminal writes unseen, terminal quits its agent, mine writes", "mine", true),
    // It is at work, or what it started is, or was since
    ("mine writes, other begins", "mine", false),
    ("other begins, mine writes", "mine", false),
    ("other begins, mine begins on a busy Mac, other saves, other stops, mine gets its snapshot", "mine", false),
    ("other leaves a server, mine writes", "mine", false),
    ("other leaves a server, mine writes, other ends its server", "mine", false),
    ("other leaves a server, mine writes, other ends", "mine", false),
    ("other asks beside its agents, mine writes", "mine", false),
    // It wrote since, one after the other: the last turn can be undone, and with it gone the one before
    ("mine writes, other writes", "other", true),
    ("mine writes, other writes", "mine", false),
    ("mine writes, other writes, other reads", "mine", false),
    ("mine writes, other writes below", "mine", false),
    ("mine writes, other writes, other closes", "mine", false),
    ("mine writes, other writes, other sleeps", "mine", false),
    ("mine writes, other writes, other ends", "mine", false),
    ("mine writes, other writes, other goes over an update", "mine", false),
    ("mine writes, other writes, other moves elsewhere, other reads", "mine", false),
    ("mine writes, other writes, other writes, other undoes its last", "mine", false),
    ("mine writes, other writes, other writes, other undoes its last, other undoes all", "mine", true),
    (
        "mine writes ours, other writes ours, mine writes ours, other writes ours, other undoes its last, "
            + "mine undoes its last, other undoes all", "mine", true
    ),
    // It can't be told
    ("other writes, mine writes, other starts again", "mine", false),
    ("other begins, mine writes, other stops, other loses its trail", "mine", false),
    ("other reads, mine writes, other writes, other loses its last snapshot", "mine", false)
])
func aTurnIsUndoneUnlessAnotherChatChangedSomethingSince(steps: String, whose: String, goes: Bool) async throws {
    let w = try await world(agents: [agent])
    defer { w.d.stop() }
    var beside = try await Beside(w)
    for step in steps.components(separatedBy: ", ") { try await beside.take(step) }
    let id = try #require(beside.ids[whose]), turn = try #require(try w.d.store.turns(session: id).last)
    guard goes else {
        return await expectRefusal(says: "Another agent has worked in this folder since", "\(steps)") {
            try await w.c.call(SessionTurnUndo(id: id, turn: turn.id))
        }
    }
    func files() -> [String: String] {
        ["mine", "other", "ours"].reduce(into: [:]) {
            $0[$1] = try? String(contentsOfFile: "\(beside.folder.path)/\($1).txt", encoding: .utf8)
        }
    }
    var left = files()
    #expect(left.removeValue(forKey: steps.contains("ours") ? "ours" : whose) != nil)
    let plan = try await w.c.call(SessionTurnUndo(id: id, turn: turn.id))
    _ = try await w.c.call(SessionTurnUndo(id: id, turn: turn.id, apply: true, state: plan.state))
    #expect(files() == left)   // the turn's file is gone, and nobody else's
}
