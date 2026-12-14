// Source Control's split: how tall the changes and the graph under them are, and the divider that sizes the graph.
import AppKit
import DesignKit
import KelpKit

extension SourceControlController {
    /// Opens the Git page of the project on screen, where the graph has the room for all of the history.
    func openPage() {
        if let home = app.worktree(worktreeId) { GitPageTab.open(home.repoId, app) }
    }

    /// The graph is a pane of its own under the changes, as in VS Code, so a long list of changes never pushes it out
    /// of sight. Its header folds it, and dragging the header sizes it.
    func layoutGraph() {
        let has = !commits.isEmpty && !empty.showing, open = has && !collapsed.contains(Section.graph.rawValue)
        graphBar.isHidden = !has
        graphBar.expanded = open
        graphOutline.enclosingScrollView?.isHidden = !open
        barHeight?.constant = has ? GraphBar.height : 0
        // The height the divider was dragged to, which it keeps: a rebuild set it back to half the screen, so a graph
        // dragged taller jumped down at the next change on disk.
        let saved = UserDefaults.standard.object(forKey: "scm.graphHeight") as? CGFloat
        graphHeight?.constant = saved ?? 0
        graphHeight?.isActive = open && saved != nil
        changesHug?.isActive = open   // the changes are as tall as their rows; the graph has the rest
        changesCap?.isActive = false
        fitChanges()
        graphClosed?.isActive = !open
    }

    /// Gives the changes their rows' height, up to half the room the two lists share, until the divider is dragged;
    /// then what the graph leaves at the height it was dragged to. The graph takes the rest. Worked out from the lists' room
    /// as it stands, so it never asks the window to grow. The changes keep at least their rows' height, up to 80 pt
    /// (`changesRoom`).
    /// When `moving` (a few rows came or went), the changes grow or shrink to their new height and the graph moves with
    /// them, rather than jump by a row.
    func fitChanges(moving: Bool = false) {
        guard changesMoving == 0 || moving else { return }   // each step of a move lays the panel out again
        var wanted: [(NSLayoutConstraint?, CGFloat)] = [(changesRoom, min(80, changesRows))]
        if changesHug?.isActive == true, let fit = changesFit() { wanted.append((changesHug, fit)) }
        let changed = wanted.compactMap { constraint, value in
            constraint.flatMap { abs($0.constant - value) > 0.5 ? ($0, value) : nil }
        }
        guard !changed.isEmpty else { return }
        guard moving, view.window?.isVisible == true, !Motion.reduced else {
            for (constraint, value) in changed { constraint.constant = value }
            return
        }
        let grows = changesRows > outline.enclosingScrollView?.frame.height ?? 0
        changesMoving += 1
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = grows ? Motion.appear : Motion.base   // what leaves goes in less time than what comes takes
            ctx.timingFunction = CAMediaTimingFunction(name: grows ? .easeOut : .easeIn)
            for (constraint, value) in changed { constraint.animator().constant = value }
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {   // AppKit runs it on the main thread
                guard let self else { return }
                self.changesMoving -= 1
                if self.changesMoving == 0 { self.fitChanges() }   // what changed while it moved
            }
        }
    }

    /// The changes' height: once the divider was dragged, what the graph leaves at that height, as in VS Code, with
    /// empty room under a few rows; until then their rows', up to half the room the two lists share, so the graph
    /// follows right under them.
    private func changesFit() -> CGFloat? {
        guard let changes = outline.enclosingScrollView, let graph = graphOutline.enclosingScrollView else {
            return nil
        }
        let both = changes.frame.height + graph.frame.height
        guard both > 0 else { return nil }
        if graphHeight?.isActive == true, let dragged = graphHeight?.constant {
            return max(both - dragged, min(80, changesRows))
        }
        return max(min(changesRows, both - min(both / 2, max(0, both - 80))), min(80, changesRows))
    }

    /// Puts the divider (the graph bar's top) at `top`, a height in the window, where the pointer holds it: the
    /// graph is at least 60 pt and leaves the changes their room (`changesRoom`), so it goes back up to under a few
    /// rows, where it started, rather than stop 80 pt down.
    func resizeGraph(top: CGFloat) {
        guard let gh = graphHeight, graphClosed?.isActive == false, let changes = outline.enclosingScrollView,
            let graph = graphOutline.enclosingScrollView
        else { return }
        let bottom = graph.convert(graph.bounds, to: nil).minY
        let wanted = top - graphBar.frame.height - bottom
        gh.constant = min(max(60, wanted), changes.frame.height + graph.frame.height - min(80, changesRows))
        gh.isActive = true
        fitChanges()
        UserDefaults.standard.set(gh.constant, forKey: "scm.graphHeight")
    }
}
