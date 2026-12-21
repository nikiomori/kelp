import Core
import Foundation
import KelpKit

/// The Undo of a git step taken with Kelp's buttons: a commit, a cherry-pick, a new branch, a stash. The step goes to
/// the daemon with a name (`undo`), and the banner saying it's done offers Undo for the minute the daemon keeps it.
@MainActor
enum GitStepUndo {
    /// A new name for a step's Undo.
    static func name() -> String { UUID().uuidString }

    /// Says `text` in a banner. With `undo`, its Undo takes back that step of workspace `wid`; `undone` runs once it
    /// did.
    static func offer(
        _ app: AppModel, _ wid: String, _ text: String, undo: String?, undone: @escaping @MainActor () -> Void = {}
    ) {
        guard let undo else { return Banner.show(text) }
        Banner.show(
            text, style: .done,
            action: (
                String(localized: "Undo"),
                {
                    Task {
                        if await app.call(GitUndoStep(worktreeId: wid, undo: undo)) != nil { undone() }
                        app.watchAgain(.git, app.gitKey(wid))
                    }
                }
            ), lasts: 60)
    }
}
