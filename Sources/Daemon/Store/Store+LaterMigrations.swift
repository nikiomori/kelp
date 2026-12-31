import Foundation
import GRDB

extension Store {
    /// The migrations since `session.plan`, which run after those in Store+Migrations.swift.
    static func addLater(to migrator: inout DatabaseMigrator) {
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
        migrator.registerMigration("routine.onlyIf") {
            try $0.alter(table: "routine") { $0.add(column: "onlyIf", .text) }
        }
        migrator.registerMigration("routine.once") { db in   // what Agents Overview comes back to (`Chore.overview`)
            try db.alter(table: "routine") { t in
                t.add(column: "once", .datetime)
                t.add(column: "allProjects", .boolean)
            }
        }
        addSinceBranchMaker(to: &migrator)
    }

    /// The last ones. A new one goes at the end.
    private static func addSinceBranchMaker(to migrator: inout DatabaseMigrator) {
        migrator.registerMigration("branchMaker") { db in   // the agent each branch was made by (`BranchMaker`)
            try db.create(table: "branchMaker") { t in
                t.column("repoId", .text).notNull().references("repo", onDelete: .cascade)
                t.column("branch", .text).notNull()
                t.column("agent", .text).notNull()
                t.column("at", .datetime).notNull()
                t.primaryKey(["repoId", "branch"])
            }
        }
        migrator.registerMigration("session.earlier") { db in   // the conversations it left (`Session.earlier`)
            try db.alter(table: "session") { t in t.add(column: "earlier", .text) }
        }
        migrator.registerMigration("session.asksWhole") { db in   // `Session.asksWhole`
            try db.alter(table: "session") { t in t.add(column: "asksWhole", .text) }
        }
        migrator.registerMigration("session.asksNote") { db in   // `Session.asksNote`
            try db.alter(table: "session") { t in t.add(column: "asksNote", .text) }
        }
        migrator.registerMigration("session.chosen") { db in   // `Session.chosen`
            try db.alter(table: "session") { t in t.add(column: "chosen", .text) }
        }
    }

    /// The migrations since `jointMerge`, which run after those above. A new one goes at the end.
    static func addLatest(to migrator: inout DatabaseMigrator) {
        migrator.registerMigration("jointMerge") { db in   // a project's pull requests going in together (`JointMerge`)
            try db.create(table: "jointMerge") { t in
                t.primaryKey("repoId", .text)
                t.column("number", .integer).notNull()
                t.column("head", .text).notNull()
                t.column("taken", .text).notNull()
                t.column("leftOut", .text).notNull()
                t.column("checks", .text).notNull()
            }
        }
        migrator.registerMigration("taskTree") { db in   // a goal of the user's and its tasks (`TaskTree`)
            try db.create(table: "taskTree") { t in
                t.primaryKey("id", .text)
                t.column("repoId", .text).notNull().references("repo", onDelete: .cascade)
                t.column("words", .text).notNull()
                t.column("state", .text).notNull()
                t.column("tasks", .text).notNull()
                t.column("questions", .text).notNull()
                t.column("revision", .integer).notNull()
                t.column("made", .datetime).notNull()
                t.column("told", .text)
            }
        }
        migrator.registerMigration("owedInput.typed") { db in   // `OwedInput.typed`
            try db.alter(table: "owedInput") { t in
                t.add(column: "typed", .boolean).notNull().defaults(to: false)
            }
        }
        migrator.registerMigration("session.stopped") { db in   // `StoppedWords`
            try db.alter(table: "session") { t in t.add(column: "stopped", .text) }
        }
        migrator.registerMigration("taskTree.title") { db in   // what the window says of a tree
            try db.alter(table: "taskTree") { t in
                t.add(column: "title", .text)
                t.add(column: "asked", .datetime)
                t.add(column: "changed", .datetime)
            }
        }
        migrator.registerMigration("session.turnAt") { db in   // `Session.turnAt`
            try db.alter(table: "session") { t in t.add(column: "turnAt", .datetime) }
        }
        migrator.registerMigration("session.choiceKeys") { db in   // `Session.choiceKeys`
            try db.alter(table: "session") { t in t.add(column: "choiceKeys", .text) }
        }
        migrator.registerMigration("session.choiceAt") { db in   // `Session.choiceAt`
            try db.alter(table: "session") { t in t.add(column: "choiceAt", .integer) }
        }
        migrator.registerMigration("session.landed") { db in   // `Session.landed` and `userWrote`
            try db.alter(table: "session") { t in
                t.add(column: "landed", .datetime)
                t.add(column: "userWrote", .boolean)
            }
            // Nobody knows what was written in the chats there are, so none of them closes by itself.
            try db.execute(sql: "UPDATE session SET userWrote = 1 WHERE status <> 'exited'")
        }
        migrator.registerMigration("session.questionId") { db in   // `Session.questionId`
            try db.alter(table: "session") { t in t.add(column: "questionId", .text) }
        }
        // Whether a turn changed a database (`Mark.databases`). Those from before are taken for ones that changed none.
        migrator.registerMigration("turn.databases") { db in
            try db.alter(table: "turn") { t in t.add(column: "databases", .boolean) }
            try db.execute(sql: "UPDATE turn SET databases = 0 WHERE endTree IS NOT NULL")
        }
        migrator.registerMigration("turn.undone") { db in   // `Mark.undone`
            try db.alter(table: "turn") { t in t.add(column: "undone", .text) }
        }
        migrator.registerMigration("session.waited") { db in   // `Session.waited`
            try db.alter(table: "session") { t in t.add(column: "waited", .double) }
        }
        migrator.registerMigration("taskTree.files") { db in   // `TaskTree.files`
            try db.alter(table: "taskTree") { t in t.add(column: "files", .text) }
        }
    }
}
