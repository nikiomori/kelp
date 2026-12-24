import Core
import Foundation
import GRDB

// The database's schema: every migration, in the order they ran, never edited once shipped.

extension Store {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "repo") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("path", .text).notNull().unique()
                table.column("baseBranch", .text).notNull()
                table.column("copyFiles", .jsonText).notNull()
            }
            try db.create(table: "worktree") { table in
                table.primaryKey("id", .text)
                table.column("repoId", .text).notNull().references("repo", onDelete: .cascade)
                table.column("branch", .text).notNull()
                table.column("path", .text).notNull()
                table.column("note", .text).notNull()
                table.column("archived", .boolean).notNull()
                table.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "session") { table in
                table.primaryKey("id", .text)
                table.column("worktreeId", .text)
                table.column("cwd", .text).notNull()
                table.column("command", .text).notNull()
                table.column("agent", .text)
                table.column("status", .text).notNull()
                table.column("unread", .boolean).notNull()
                table.column("pid", .integer).notNull()
                table.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "diffComment") { table in
                table.primaryKey("id", .text)
                table.column("worktreeId", .text).notNull()
                table.column("file", .text).notNull()
                table.column("startLine", .integer).notNull()
                table.column("endLine", .integer).notNull()
                table.column("quote", .text).notNull()
                table.column("text", .text).notNull()
                table.column("state", .text).notNull()
            }
        }
        migrator.registerMigration("v2") { db in
            try db.alter(table: "session") { table in
                table.add(column: "title", .text).notNull().defaults(to: "")
                table.add(column: "titleManual", .boolean).notNull().defaults(to: false)
                table.add(column: "summary", .text).notNull().defaults(to: "")
                table.add(column: "argv", .jsonText).notNull().defaults(to: "[]")
            }
        }
        migrator.registerMigration("v3") { db in
            try db.alter(table: "worktree") { table in
                table.add(column: "issue", .text).notNull().defaults(to: "")
                table.add(column: "issueURL", .text).notNull().defaults(to: "")
                table.add(column: "linearIssueId", .text).notNull().defaults(to: "")
                table.add(column: "prNumber", .integer)
                table.add(column: "prURL", .text).notNull().defaults(to: "")
            }
        }
        migrator.registerMigration("v4") { db in
            try db.alter(table: "worktree") { t in t.add(column: "base", .text).notNull().defaults(to: "") }
        }
        migrator.registerMigration("v5") { db in
            try db.alter(table: "session") { t in t.add(column: "statusAt", .datetime) }
        }
        migrator.registerMigration("v6") { db in
            try db.create(table: "uiState") { table in
                table.primaryKey("key", .text)
                table.column("value", .text).notNull()
            }
            // A workspace's layout is deleted with the workspace, however the workspace is removed (removing its
            // project cascades here too).
            try db.execute(
                sql:
                    "CREATE TRIGGER uiStateLayout AFTER DELETE ON worktree BEGIN DELETE FROM uiState WHERE key = 'layout/' || OLD.id; END"
            )
        }
        migrator.registerMigration("v7") { db in
            try db.alter(table: "session") { t in t.add(column: "workDir", .text) }
        }
        migrator.registerMigration("v8") { db in
            try db.alter(table: "session") { t in t.add(column: "progress", .integer) }
        }
        migrator.registerMigration("v9") { db in
            try db.alter(table: "session") { t in t.add(column: "exitCode", .integer) }
        }
        migrator.registerMigration("v10") { db in
            try db.alter(table: "session") { t in t.add(column: "profile", .text) }
        }
        migrator.registerMigration("v11") { db in   // a workspace's review comments go with it (its project's removal included)
            try db.execute(sql: "DELETE FROM diffComment WHERE worktreeId NOT IN (SELECT id FROM worktree)")
            try db.execute(
                sql: """
                    CREATE TRIGGER worktreeComments AFTER DELETE ON worktree
                    BEGIN DELETE FROM diffComment WHERE worktreeId = OLD.id; END
                    """)
        }
        migrator.registerMigration("v12") { db in
            try db.alter(table: "session") { t in t.add(column: "tmux", .text) }
        }
        migrator.registerMigration("v13") { db in
            for table in ["repo", "worktree", "session"] {
                try db.alter(table: table) { t in t.add(column: "revision", .integer) }
            }
        }
        migrator.registerMigration("v14") { db in
            try db.alter(table: "session") { table in
                table.add(column: "goal", .text)
                table.add(column: "background", .text)
            }
        }
        migrator.registerMigration("v15") { db in
            try db.alter(table: "session") { t in t.add(column: "running", .text) }
        }
        migrator.registerMigration("v16") { db in
            try db.alter(table: "session") { t in t.add(column: "awaiting", .text) }
        }
        migrator.registerMigration("v17") { db in   // routines go with their project, runs with their routine
            try db.create(table: "routine") { table in
                table.primaryKey("id", .text)
                table.column("name", .text).notNull()
                table.column("repoId", .text).notNull().references("repo", onDelete: .cascade)
                table.column("agent", .text).notNull()
                table.column("model", .text)
                table.column("prompt", .text).notNull()
                table.column("every", .text).notNull()
                table.column("time", .integer).notNull()
                table.column("weekday", .integer).notNull()
                table.column("enabled", .boolean).notNull()
                table.column("onWake", .boolean).notNull()
                table.column("worktreeId", .text)
                table.column("checked", .datetime).notNull()
                table.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "routineRun") { table in
                table.primaryKey("id", .text)
                table.column("routineId", .text).notNull().indexed().references("routine", onDelete: .cascade)
                table.column("sessionId", .text)
                table.column("due", .datetime).notNull()
                table.column("started", .datetime).notNull()
                table.column("ended", .datetime)
                table.column("outcome", .text).notNull()
                table.column("summary", .text).notNull()
            }
        }
        migrator.registerMigration("v18") { db in
            try db.alter(table: "session") { table in
                table.add(column: "limitHit", .text)
                table.add(column: "continueAt", .datetime)
            }
        }
        migrator.registerMigration("v19") { db in try db.alter(table: "session") { t in t.add(column: "parent", .text) }
        }
        migrator.registerMigration("v20") { db in
            try db.alter(table: "session") { t in t.add(column: "subagents", .text) }
        }
        migrator.registerMigration("v21") { db in
            try db.alter(table: "session") { t in t.add(column: "subagentTasks", .text) }
        }
        migrator.registerMigration("v22") { db in
            try db.create(table: "owedInput") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("session", .text).notNull().indexed().references("session", onDelete: .cascade)
                table.column("text", .text).notNull()
                table.column("draft", .boolean).notNull()
                table.column("paste", .boolean).notNull()
                table.column("report", .boolean).notNull()
            }
        }
        migrator.registerMigration("v23") { db in
            try db.alter(table: "session") { t in t.add(column: "subagentRuns", .text) }
        }
        migrator.registerMigration("session.startedBy") { db in
            try db.alter(table: "session") { t in t.add(column: "startedBy", .text) }
        }
        migrator.registerMigration("session.browser") { db in
            try db.alter(table: "session") { t in t.add(column: "browser", .text) }
        }
        migrator.registerMigration("session.quiet") { db in
            try db.alter(table: "session") { table in
                table.add(column: "quietSince", .datetime)
                table.add(column: "guessed", .boolean)
            }
        }
        migrator.registerMigration("session.choices") { db in
            try db.alter(table: "session") { t in t.add(column: "choices", .text) }
        }
        migrator.registerMigration("uiState.viewed") { db in   // a workspace's read marks go with it, as its layout does
            try db.execute(
                sql:
                    "CREATE TRIGGER uiStateViewed AFTER DELETE ON worktree BEGIN DELETE FROM uiState WHERE key = 'viewed/' || OLD.id; END"
            )
        }
        migrator.registerMigration("diffComment.side") { db in
            try db.alter(table: "diffComment") { table in
                table.add(column: "side", .text)
                table.add(column: "commit", .text)
            }
        }
        // an agent's turns, kept for the diff of any of them; they go with their session
        migrator.registerMigration("turn") { db in
            try db.create(table: "turn") { table in
                table.primaryKey("id", .text)
                table.column("session", .text).notNull().indexed()
                table.column("tree", .text).notNull()
                table.column("head", .text)
                table.column("folder", .text).notNull()
                table.column("prompt", .text).notNull()
                table.column("at", .datetime).notNull()
            }
            try db.execute(
                sql:
                    "CREATE TRIGGER sessionTurns AFTER DELETE ON session BEGIN DELETE FROM turn WHERE session = OLD.id; END"
            )
        }
        migrator.registerMigration("diffComment.author") { db in
            try db.alter(table: "diffComment") { t in t.add(column: "author", .text) }
        }
        migrator.registerMigration("diffComment.onCommit") { db in
            try db.alter(table: "diffComment") { t in t.add(column: "onCommit", .text) }
        }
        migrator.registerMigration("session.origin") { db in
            try db.alter(table: "session") { t in t.add(column: "origin", .text) }
        }
        migrator.registerMigration("worktree.madeBy") { db in
            try db.alter(table: "worktree") { t in t.add(column: "madeBy", .text) }
        }
        // a project's databases: added by hand, or the changes made to a found one
        migrator.registerMigration("database") { db in
            try db.create(table: "database") { table in
                table.primaryKey("id", .text)   // repoId/name
                table.column("repoId", .text).notNull().indexed().references("repo", onDelete: .cascade)
                table.column("byHand", .boolean).notNull()
                table.column("json", .text).notNull()   // the Database, as sent
            }
        }
        migrator.registerMigration("databaseLibrary") { db in   // "All my projects": databases of no project
            try db.create(table: "databaseLibrary") { table in
                table.primaryKey("id", .text)   // its name
                table.column("json", .text).notNull()
            }
        }
        // Only the user marks a database as production, so the marks Kelp guessed from a host or a name are removed,
        // once. Kelp didn't keep who set a mark, so all of them go; a server elsewhere stays read-only for agents
        // through its access.
        migrator.registerMigration("database.productionByHand") { db in
            for table in ["database", "databaseLibrary"] {
                for row in try Row.fetchAll(db, sql: "SELECT id, json FROM \(table)") {
                    let id: String = row["id"], json: String = row["json"]
                    guard
                        var info = Log.store.attempt(
                            "reading the saved database \(id)",
                            {
                                try JSONDecoder().decode(DatabaseInfo.self, from: Data(json.utf8))
                            }),
                        info.production
                    else { continue }
                    info.production = false
                    if info.environment == .production { info.environment = nil }
                    if info.isRemote, info.access == .ask || info.access == .free { info.access = .read }
                    let out = String(decoding: try JSONEncoder().encode(info), as: UTF8.self)
                    try db.execute(sql: "UPDATE \(table) SET json = ? WHERE id = ?", arguments: [out, id])
                }
            }
        }
        // Copies what the daemon decides by or keeps for itself out of the app's state, which `state.set` writes as
        // it's told. The user's trust is copied as it was, and the port forwardings (kept there as a JSON string of
        // their JSON) are copied as their JSON. They are copied, not moved, so an older daemon on this store (a
        // downgrade) still finds them where it looks. From here on, daemonState is what counts.
        migrator.registerMigration("daemonState") { db in
            try db.create(table: "daemonState") { table in
                table.primaryKey("key", .text)
                table.column("value", .text).notNull()
            }
            try db.execute(
                sql: """
                    INSERT INTO daemonState (key, value)
                    SELECT key, value FROM uiState WHERE key IN ('lsp.trusted', 'extensions.trusted')
                    """)
            try db.execute(
                sql: """
                    INSERT INTO daemonState (key, value)
                    SELECT key, json_extract(value, '$') FROM uiState
                    WHERE key = 'ports.forwards' AND json_valid(value) AND json_type(value) = 'text'
                    """)
        }
        migrator.registerMigration("session.role") { db in   // the job Kelp started it for (`SessionRole`)
            try db.alter(table: "session") { t in t.add(column: "role", .text) }
        }
        // Sessions are read by their workspace (an agent's every acting call, `ending`) and by who started them
        // (`endChildren`), so these indexes look them up instead of reading every session.
        migrator.registerMigration("session.indexes") { db in
            try db.create(index: "session_worktreeId", on: "session", columns: ["worktreeId"])
            try db.create(index: "session_parent", on: "session", columns: ["parent"])
        }
        migrator.registerMigration("session.env") { db in   // what `kelp session new --env` set (`Session.env`)
            try db.alter(table: "session") { t in t.add(column: "env", .text) }
        }
        migrator.registerMigration("session.branchFolder") { db in   // the agent's worktree (`Session.branchFolder`)
            try db.alter(table: "session") { t in t.add(column: "branchFolder", .text) }
        }
        migrator.registerMigration("session.interruptedAt") { db in   // a turn Kelp's going down cut short
            try db.alter(table: "session") { t in t.add(column: "interruptedAt", .datetime) }
        }
        migrator.registerMigration("session.codexThread") { db in
            try db.alter(table: "session") { t in t.add(column: "codexThread", .blob) }
        }
        migrator.registerMigration("session.page") { db in   // the artifact page its turn works on (`Session.page`)
            try db.alter(table: "session") { t in t.add(column: "page", .text) }
        }
        migrator.registerMigration("session.kelpProfile") { db in   // the Kelp profile it runs under
            try db.alter(table: "session") { t in t.add(column: "kelpProfile", .text) }
        }
        migrator.registerMigration("routine.chore") { db in   // a routine Kelp keeps for itself (`Routine.chore`)
            try db.alter(table: "routine") { t in t.add(column: "chore", .text) }
        }
        migrator.registerMigration("session.shellCommand") { db in   // a terminal's command (`Session.shellCommand`)
            try db.alter(table: "session") { t in t.add(column: "shellCommand", .text) }
        }
        migrator.registerMigration("session.resume") { db in   // a program's way back (`Session.resume`)
            try db.alter(table: "session") { t in t.add(column: "resume", .text) }
        }
        migrator.registerMigration("session.step") { db in   // what its tool does now (`Session.step`)
            try db.alter(table: "session") { t in t.add(column: "step", .text) }
        }
        migrator.registerMigration("session.reportedBy") { db in   // who reports its status (`Session.reportedBy`)
            try db.alter(table: "session") { t in t.add(column: "reportedBy", .text) }
        }
        migrator.registerMigration("session.lastReport") { db in   // what its program said last (`Session.lastReport`)
            try db.alter(table: "session") { t in t.add(column: "lastReport", .text) }
        }
        migrator.registerMigration("session.passwordPrompt") { db in   // `Session.passwordPrompt`
            try db.alter(table: "session") { t in t.add(column: "passwordPrompt", .boolean) }
        }
        migrator.registerMigration("session.pages") { db in   // the artifact pages it has used (`Session.pages`)
            try db.alter(table: "session") { t in t.add(column: "pages", .text) }
        }
        // A paste's end mark that got into a name made from the first prompt, before the typing followed a paste
        // across its pieces (`LiveSession.State.notePaste`).
        migrator.registerMigration("session.title.pasteMarks") { db in
            for (table, column) in [("session", "title"), ("worktree", "note")] {
                try db.execute(
                    sql: """
                        UPDATE \(table) SET \(column) = trim(replace(replace(\(column), '[200~', ''), '[201~', ''))
                        WHERE \(column) LIKE '%[200~%' OR \(column) LIKE '%[201~%'
                        """)
            }
        }
        migrator.registerMigration("session.typed") { db in   // an agent typed into a terminal (`Session.typed`)
            try db.alter(table: "session") { t in t.add(column: "typed", .text) }
        }
        migrator.registerMigration("session.plan") { db in   // the plan its agent keeps (`Session.plan`)
            try db.alter(table: "session") { t in t.add(column: "plan", .text) }
        }
        migrator.registerMigration("turn.endTree") { db in   // the folder as a turn left it (`Mark.endTree`)
            try db.alter(table: "turn") { t in t.add(column: "endTree", .text) }
        }
        // What the agent's own "don't ask again" would allow for this chat (`Session.allowsForSession`).
        migrator.registerMigration("session.allowsForSession") { db in
            try db.alter(table: "session") { t in t.add(column: "allowsForSession", .text) }
        }
        migrator.registerMigration("session.lineSent") { db in   // `Session.lineSent`
            try db.alter(table: "session") { t in t.add(column: "lineSent", .boolean) }
        }
        migrator.registerMigration("session.answered") { db in   // `Session.answered`
            try db.alter(table: "session") { t in t.add(column: "answered", .boolean) }
        }
        migrator.registerMigration("session.choiceNotes") { db in   // `Session.choiceNotes`
            try db.alter(table: "session") { t in t.add(column: "choiceNotes", .text) }
        }
        migrator.registerMigration("session.given") { db in   // the chats it may read, the ids it had
            try db.alter(table: "session") { t in
                t.add(column: "given", .text)
                t.add(column: "was", .text)
            }
        }
        migrator.registerMigration("session.next") { db in   // messages held for its turn's end, and what it asks
            try db.alter(table: "session") { t in
                t.add(column: "next", .text)
                t.add(column: "questions", .text)
            }
        }
        migrator.registerMigration("session.nextHeld") { db in   // `Session.nextHeld`
            try db.alter(table: "session") { t in t.add(column: "nextHeld", .integer) }
        }
        migrator.registerMigration("session.follow") { db in   // the pull request seen through to its merge
            try db.alter(table: "session") { t in t.add(column: "follow", .text) }
        }
        return migrator
    }
}
