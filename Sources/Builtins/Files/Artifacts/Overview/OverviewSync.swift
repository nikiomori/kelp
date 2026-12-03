import AppKit
import Core
import DesignKit
import KelpKit
import WorkbenchKit

/// Sync… in Artifacts Overview: Kelp can't sign in to claude.ai, but Claude can save a page's files to disk with its
/// artifact tools. The sheet counts the copies first; on Sync, Kelp starts a Claude chat that runs
/// `kelp artifact sync --all`, as Tidy Up starts its own. Its box keeps the nightly sync on or off: Kelp's own chore
/// (`Routine.artifactSync`), which belongs to no project and shows on the Overview's bar.
/// Limit: only Claude Code has those tools, so only it is asked.
@MainActor
enum OverviewSync {
    static let title = "Sync artifacts"

    /// The pages the sync can make whole that are whole on this Mac.
    static func whole(_ pages: [OverviewPage]) -> Int {
        pages.count { PageCopies.syncs($0.item) && $0.item.copy == .full }
    }

    static func ask(_ model: OverviewModel) {
        let pages = model.pages.filter { PageCopies.syncs($0.item) }
        let partial = pages.count { $0.item.copy == .partial }, none = pages.count { $0.item.copy == nil }
        let alert = NSAlert()
        alert.messageText = String(localized: "Sync Pages from claude.ai")
        let short = partial + none
        let counts = String(
            localized: "\(pages.count - short) whole on this Mac, \(partial) without pictures, \(none) with no copy.")
        let next =
            short == 0
            ? String(localized: "Every page opens without the network.")
            : String(
                localized: "Kelp can't sign in to claude.ai: a Claude chat saves the rest to disk and checks them.")
        alert.informativeText = counts + " " + next
        let nightly = NSButton(
            checkboxWithTitle: String(localized: "Then keep them in sync every night"), target: nil,
            action: nil)
        let chore = Self.chore(model.app)
        // Ticked while the nightly sync is on, and for a first sync; unticking it turns the sync off.
        nightly.state = chore.map(\.enabled) ?? (short > 0) ? .on : .off
        alert.accessoryView = nightly
        alert.addButton(withTitle: short > 0 ? String(localized: "Sync \(short) Pages") : String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        Task {
            guard await runSheet(alert) == .alertFirstButtonReturn else { return }
            // While the nightly sync runs, its chat is the sync asked for: a second would write the same pages.
            if let syncing = syncing(model.app) {
                model.app.workbench.focus(session: syncing)
            } else if short > 0 {
                await start(model.app)
            }
            await keep(model.app, nightly: nightly.state == .on)
        }
    }

    /// The chat of the nightly sync's run that works or asks now.
    static func syncing(_ app: AppModel) -> String? {
        guard let chore = chore(app) else { return nil }
        return app.latest(RoutinesEvent.self)?.runs.first {
            $0.routineId == chore.id && [.running, .asked].contains($0.outcome)
        }?.sessionId
    }

    /// The nightly sync, wherever it was asked for: there's one for the Mac.
    static func chore(_ app: AppModel) -> Routine? {
        app.latest(RoutinesEvent.self)?.routines.first { $0.chore == .artifactSync }
    }

    /// Starts the chat in the project on screen (else the first).
    private static func start(_ app: AppModel) async {
        guard let worktree = here(app) else { return }
        let create = app.workbench.sized(
            SessionCreate(
                worktreeId: worktree.id, agent: Session.claudeAgent, prompt: Routine.artifactSyncPrompt, title: title))
        guard let session = await app.call(create) else { return }
        app.upsert(session)
        app.workbench.open(TabURI.session(session.id))
    }

    /// Turns the nightly sync on or off, adding it the first time. Kelp keeps it in a project on this Mac, the one on
    /// screen when it can (`Routines.home`).
    static func keep(_ app: AppModel, nightly: Bool) async {
        guard let known = await app.call(RoutineList()) else { return }
        if var chore = known.routines.first(where: { $0.chore == .artifactSync }) {
            guard chore.enabled != nightly else { return }
            chore.enabled = nightly
            await app.call(RoutineSet(routine: chore))
        } else if nightly, let worktree = here(app) {
            await app.call(RoutineSet(routine: .artifactSync(repoId: worktree.repoId)))
        }
    }

    /// The workspace on screen, else the first in the sidebar; never one of Kelp's own chores' groups.
    private static func here(_ app: AppModel) -> Worktree? {
        let open = app.openWorkspaces
        return open.first { $0.id == app.workbench.workspaceId } ?? open.first
    }
}
