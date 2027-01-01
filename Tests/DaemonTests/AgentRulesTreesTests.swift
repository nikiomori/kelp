import Core
import Testing

@testable import Daemon
@testable import DaemonTestKit

// The agent rules' table (`whoMayDoWhat`), for the chats that work on a goal's tasks.

/// A task's chat shows its own work and puts that in, never another's.
@Test func whoMayDoWhatWithATask() throws {
    let r = try RuleRecords()
    defer { r.d.stop() }
    let mine = try r.session { $0.agent = "claude" }, theirs = try r.session { $0.agent = "claude" }
    let draft = TreeDraft(words: "This?", options: [.init(name: "A")]), proof = TreeProof(after: "/after.png")
    let table: [(Caller, any Answered, Bool, String)] = [
        (.session(mine.id), TreeShow(session: mine.id, draft: draft), true, "it shows its task's draft"),
        (.session(mine.id), TreeShow(session: theirs.id, draft: draft), false, "but not another's"),
        (.session(mine.id), TreeProve(session: mine.id, proof: proof), true, "it shows what it built"),
        (.session(mine.id), TreeProve(session: theirs.id, proof: proof), false, "but not for another"),
        (.session(mine.id), TreeMain(session: mine.id), true, "it puts its own task in main"),
        (.session(mine.id), TreeMain(session: theirs.id), false, "but not another's"),
        (.session(mine.id), ProjectPage(repoId: r.repo.id), true, "it reads what the manager knows"),
        (.session(mine.id), ProjectKnow(repoId: r.repo.id, told: "Merge at once"), false, "and adds nothing to it")
    ]
    try expectRows(r.d, table)
}
