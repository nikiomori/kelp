// A sidebar row under the pointer: the + and the badges stepping aside, the slot's action (✕ or the fold).
import AppKit
import Core
import DesignKit
import WorkbenchKit

extension SidebarCell {
    /// Brings in the + while the badges step aside (or out, where the name needs the room) in one movement, because
    /// separately they jumped. The slot follows a moment later, and goes back at once. Under Reduce Motion it all
    /// happens at once. The badges keep their dots, and each spells out its words only under the pointer itself
    /// (`spell`), so the row doesn't grow as the pointer passes over it.
    func showHoverControls(_ on: Bool) {
        // A chat's row under the pointer lights the tabs it opened (`Workbench.point`).
        if case .agent(let id) = node.kind, on != hovering {
            app.workbench.point(at: on ? ChatTabs(app: app).chat(of: id) : nil)
        }
        hovering = on
        if on {
            reveal.after(Motion.settle) { [weak self] in self?.showAction() }
        } else {
            reveal.cancel()
            showAction()
        }
        // The + fades in where it stands. When it moved with the rest, it flew in from where it last was, over the
        // badges.
        let coming = on && add?.isHidden == true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.fast)
            ctx.allowsImplicitAnimation = true
            add?.isHidden = !on
            if case .agent(let id) = node.kind, let session = app.session(id) {
                showMarkButton(id)
                showChip(session)
            }
            fitBadges()
            layoutSubtreeIfNeeded()
            guard coming, let add else { return }
            add.layer?.removeAllAnimations()
            guard !Motion.reduced else { return }
            let fade = CABasicAnimation(keyPath: "opacity")   // faint while the badges still move out of the +'s way
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Motion.fast
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            add.layer?.add(fade, forKey: "fadeIn")
        }
    }

    /// Spells out a git mark under the pointer: the changes dot shows its counts, and a failed CI's dot shows "CI". The
    /// mark stays while the pointer is on it, whatever room the name needs, because if hidden it would go out from
    /// under the pointer and come back.
    func spell(_ badge: NSView?, _ on: Bool) {
        if on { spelling = badge } else if spelling === badge { spelling = nil }
        if badge === pr { updateBadges() } else { showChanges() }
        ciMark.spelled = spelling === ci
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.fast)
            ctx.allowsImplicitAnimation = true
            fitBadges()
            layoutSubtreeIfNeeded()
        }
    }

    /// Fills the slot with `view` at rest, and the row's action over it under the pointer. The slot tracks the pointer
    /// for both.
    func fillSlot(_ view: NSView) {
        rest = view
        slot.translatesAutoresizingMaskIntoConstraints = false
        for subview in [view, action] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(subview)
            NSLayoutConstraint.activate([
                subview.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                subview.centerYAnchor.constraint(equalTo: slot.centerYAnchor)
            ])
        }
        NSLayoutConstraint.activate([
            slot.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            slot.heightAnchor.constraint(equalToConstant: Metrics.iconSlot),
            action.widthAnchor.constraint(equalToConstant: Metrics.iconSlot),
            action.heightAnchor.constraint(equalToConstant: Metrics.iconSlot)
        ])
        addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    /// The slot's click: an agent's ✕ closes its chat, and an arrow folds its row. With ⌥ (`option`), a project's
    /// arrow folds or opens every project.
    func acted(option: Bool = NSApp.currentEvent?.isClick(with: .option) == true) {
        switch node.kind {
        case .agent(let id): app.workbench.closeChat(session: id)
        case .file(let id, let uri): app.workbench.closeTab(uri: uri, workspace: id)
        case .page(let id, let tab): app.workbench.closePage(tab, workspace: id)
        case .project where option: owner?.foldAllProjects(like: node)
        default: owner?.toggle(node)
        }
    }

    /// Shows the action in the slot under the pointer. A row with nothing to fold keeps what it shows.
    func showAction() {
        var on = hovering && owner?.renaming == nil
        switch node.kind {
        case .agent, .file, .page: break
        case .files, .pages: on = false   // the whole row folds it, and its chevron says how it is
        default:
            // A folded project has no rows under it when its chats are all on one screen, and still opens.
            let folded: Bool = if case .project = node.kind { owner?.isCollapsed(node) == true } else { false }
            on = on && (!node.children.isEmpty || folded)
            showFold()
        }
        guard action.isHidden == on else { return }
        slot.crossfade()
        action.isHidden = !on
        // Fade the rest view, not hide it, because the view decides on its own whether it shows (a read agent's mark
        // hides itself), and unhiding it brought back a ✓.
        rest?.alphaValue = on ? 0 : 1
    }

    /// The chevron turns as the row folds.
    func showFold() {
        let folded = owner?.isCollapsed(node) ?? false
        action.image = .symbol(
            folded ? "chevron.right" : "chevron.down",
            folded ? String(localized: "Expand") : String(localized: "Collapse"))
        action.toolTip = action.image?.accessibilityDescription
        if let was = shownFolded, was != folded, !action.isHidden { action.turn(from: folded ? -.pi / 2 : .pi / 2) }
        shownFolded = folded
    }

    /// Returns whether `point` is on the slot's action. The row's card then waits, since the user is deciding what to
    /// do with the row. `point` is in window coordinates.
    func overAction(_ point: NSPoint) -> Bool { !action.isHidden && actionArea.contains(convert(point, from: nil)) }
    /// The area the action answers in. It is a little wider than what's drawn, from the pill's edge to the name, and as
    /// high as the pill.
    var actionArea: NSRect { action.convert(action.bounds, to: self).insetBy(dx: -3, dy: -4) }
}
