import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

/// What the rules read about a call (`Daemon.allow`), with nothing running: a daemon that isn't started, and the
/// records of a project, a workspace of it, another one (`elsewhere`) and the user's terminal. No repository, socket
/// or PTY.
struct RuleRecords {
    let d: Daemon, repo: Repo, wt: Worktree, elsewhere: Worktree, term: Session

    init() throws {
        d = try Daemon(root: tmp())
        repo = Repo(name: "p", path: tmp().path)
        wt = Worktree(repoId: repo.id, branch: "feat/x", path: tmp().path)
        elsewhere = Worktree(repoId: repo.id, branch: "o", path: "/tmp/o")
        term = Session(worktreeId: wt.id, cwd: "/tmp", command: "cat", argv: ["cat"])
        try d.store.save(repo)
        try d.store.save(Worktree(repoId: repo.id, branch: "main", path: repo.path))
        try d.store.save(wt)
        try d.store.save(elsewhere)
        try d.store.save(term)
    }

    /// A session of `wt`, saved as `set` leaves it.
    func session(_ set: (inout Session) -> Void) throws -> Session {
        var record = Session(worktreeId: wt.id, cwd: "/tmp", command: "cat", argv: ["cat"])
        set(&record)
        try d.store.save(record)
        return record
    }
}

/// Expects `call` refused: by the rules (`RPCError.refused`), or, given `says`, by an error whose message says that
/// (any case), the reason. Any error isn't enough: a missing record, a timeout or a failed git would pass for one.
func expectRefusal<T>(
    says: String? = nil, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation,
    _ call: () async throws -> T
) async {
    let e = await #expect(throws: RPCError.self, comment, sourceLocation: sourceLocation) { _ = try await call() }
    guard let e else { return }
    let refused = says.map { e.message.localizedCaseInsensitiveContains($0) } ?? e.isRefusal
    #expect(
        refused, "\(comment.map { "\($0): " } ?? "")\(says ?? "a rules refusal") ≠ \(e.message)",
        sourceLocation: sourceLocation)
}

/// Each row's call allowed or refused by the rules (`RPCError.refused`), not by any error: a missing record or a store's
/// would pass for a refusal.
func expectRows(_ daemon: Daemon, _ table: [(Caller, any Answered, Bool, String)]) throws {
    for (caller, m, allowed, why) in table {
        var refused = false
        do { try daemon.allow(m, conn: 0, caller: caller) } catch let e as RPCError where e.isRefusal {
            refused = true
        } catch {
            Issue.record("\(why): not a refusal but \(error)")
        }
        #expect(refused != allowed, "\(why): \(caller), \(type(of: m).name)")
    }
}
