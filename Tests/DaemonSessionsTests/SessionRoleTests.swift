import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

private let fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])

/// A reviewer is one by its record, not its title: the role it's started with is kept, and a restart keeps it.
@Test func aReviewersRoleIsKeptAndSurvivesARestart() async throws {
    let w = try daemon(agents: [fake])
    defer { w.d.stop() }
    let reviewer = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "fake").started(as: .reviewer))
    #expect(reviewer.role == .reviewer)
    #expect(try await w.c.call(SessionList()).first { $0.id == reviewer.id }?.role == .reviewer)
    let again = try await w.c.call(SessionRestart(id: reviewer.id, resume: false))
    #expect(again.role == .reviewer)
    let plain = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "fake"))
    #expect(plain.role == nil)
}
