import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// How a session said its state last: an OSC 7501 report its program printed, `kelp report`, or a hook.
private enum Said {
    case printed(String), report(String), hook(String)
}

/// A program's last done or failed report (OSC 7501, `kelp report`) stays on its record once it exits, and so do the
/// words of a failure it reported; one that said neither keeps no report, and its failure says its exit code. What a
/// hook said clears at exit, as an agent's did before, and so does what an agent with hooks reports (herdr's hooks).
@Test func aProgramsLastReportOutlivesItsExit() async throws {
    let rows: [(said: Said, agent: Bool, code: Int, kept: AgentStatus?, summary: String?)] = [
        (.printed("state=done"), false, 0, .done, nil),
        (.printed("state=error:msg=dGVzdHMgZmFpbGVk"), false, 1, .error, "tests failed"),
        (.printed("state=working"), false, 3, nil, "Ended with an error (exit code 3)"),
        (.report("done"), false, 0, .done, nil),
        (.hook("done"), true, 0, nil, nil),   // an agent's hook
        (.report("done"), true, 0, nil, nil),   // a hooked agent's reports are its hooks (herdr's)
        (.hook("error"), false, 1, nil, "Ended with an error (exit code 1)")
    ]
    // Every program waits for it, so each has said its state before it ends.
    let gate = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: gate) }
    let wait = "while [ ! -e '\(gate)' ]; do sleep 0.05; done"
    let hooked = AgentManifest(
        id: "hooked", name: "Hooked", command: "/bin/sh", args: ["-c", wait, "x"], hooks: .settingsFlag("--settings"))
    let w = try daemon(agents: [hooked])
    defer { w.d.stop() }
    var ids: [String] = []
    for row in rows {
        let printed = if case .printed(let report) = row.said { "printf '\\033]7501;\(report)\\007'; " } else { "" }
        let s = try await w.c.call(
            row.agent
                ? SessionCreate(cwd: w.root.path, agent: hooked.id)
                : SessionCreate(cwd: w.root.path, command: "\(printed)\(wait); exit \(row.code)"))
        switch row.said {
        case .printed: break
        case .report(let state): _ = try await w.c.call(SessionReport(id: s.id, state: state))
        case .hook(let event): _ = try await w.c.call(SessionHook(id: s.id, event: event))
        }
        ids.append(s.id)
    }
    FileManager.default.createFile(atPath: gate, contents: nil)
    #expect(try await waitFor { try await w.c.call(SessionList()).allSatisfy { $0.status == .exited } })
    let all = try await w.c.call(SessionList())
    for (id, row) in zip(ids, rows) {
        let record = try #require(all.first { $0.id == id })
        #expect(record.lastReport == row.kept && record.exitCode == row.code, "\(row): \(record)")
        if let summary = row.summary { #expect(record.summary == summary, "\(row)") }
    }
}
