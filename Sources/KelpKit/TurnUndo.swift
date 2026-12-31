import AppKit
import Core
import DesignKit

/// Undoing one of the agent's turns, asked for in a diff or in the chat.
@MainActor
package enum TurnUndo {
    /// A database's line in the sheet's list: "And shop.sqlite, as it was before the turn", with what the agent did
    /// to it under it, or why it can't go back.
    private static func line(_ database: SessionTurnUndo.Database, afterFiles: Bool) -> String {
        if let cannot = database.cannot {
            return String(localized: "\(database.name) can’t go back: \(cannot) The files still can.")
        }
        let first = afterFiles ? String(localized: "And \(database.name), as it was before the turn") : ""
        return ([first] + [database.detail].compactMap { $0 }).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Shows what goes back first, in a sheet, then undoes the turn only if the folder is still as it was shown
    /// (`SessionTurnUndo`). Returns what it came to in words, and whether anything went back; nil when the user said no
    /// or it failed (the banner says why). `redone` runs after the banner's Redo.
    package static func ask(
        _ mark: SessionTurns.Mark, in app: AppModel, redone: @escaping @MainActor () async -> Void = {}
    ) async -> (words: String, undone: Bool)? {
        let sid = mark.session, turn = mark.id
        guard let plan = await app.call(SessionTurnUndo(id: sid, turn: turn)) else { return nil }
        let databases = plan.databases ?? []
        guard !plan.files.isEmpty || databases.contains(where: { $0.cannot == nil }) else {
            return (
                databases.first.map { line($0, afterFiles: false) }
                    ?? String(localized: "Nothing changed since that turn began"), false
            )
        }
        let shown = plan.files.prefix(12).joined(separator: "\n"), more = plan.files.count - 12
        let files = shown + (more > 0 ? "\n" + String(localized: "and \(more) more") : "")
        let detail =
            ([files] + databases.map { line($0, afterFiles: !plan.files.isEmpty) }).filter { !$0.isEmpty }
            .joined(separator: "\n") + "\n\n"
            + String(
                localized:
                    "Files the turn made go to the Trash; .env files stay as they are. Later turns' changes and your own edits in these files go too; Redo brings them back."
            )
        let names = databases.filter { $0.cannot == nil }.map(\.name).joined(separator: ", ")
        let title =
            plan.files.isEmpty
            ? String(localized: "Put \(names) back as it was before this turn?")
            : String(localized: "Put \(plan.files.count) files back as they were before this turn?")
        guard
            await confirm(title, detail: detail, action: String(localized: "Put Back"), destructive: true),
            let after = await app.call(
                SessionTurnUndo(
                    id: sid, turn: turn, apply: true, state: plan.state,
                    databases: databases.filter { $0.cannot == nil }.map(\.name)))
        else { return nil }
        app.turnsPutBack += 1
        let done =
            plan.files.isEmpty
            ? String(localized: "Put \(names) back as it was before the turn")
            : String(localized: "Put \(plan.files.count) files back as they were before the turn")
        Banner.show(
            done,
            action: (
                String(localized: "Redo"),
                {
                    Task {
                        guard await app.call(SessionTurnRedo(id: sid, turn: turn, state: after.state)) != nil else {
                            return
                        }
                        app.turnsPutBack += 1
                        await redone()
                    }
                }
            ), lasts: 60)
        return (
            plan.files.isEmpty
                ? String(localized: "Put \(names) back") : String(localized: "Put \(plan.files.count) files back"),
            true
        )
    }
}
