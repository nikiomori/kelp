// A built-in's button on an agent's row, beside its dots, or on a project's, beside its + (`RowMark`, `.button`): the
// page the agent drives, the project's Git page.
import AppKit
import DesignKit

extension SidebarCell {
    /// Makes the button that a built-in's mark shows as: the mark's symbol in its tint, glowing in its glow colour. It
    /// is hidden when there is no mark. A click does what the mark says (brings the page up).
    static func markButton(_ cell: SidebarCell) -> PointerButton {
        let button = PointerButton.slot { [weak cell] in cell?.buttonMark?.open?() }
        button.image = .symbol("safari")
        button.symbolConfiguration = .chrome(Metrics.iconSmall)   // a mark's symbol, as the row's other marks
        button.layer?.shadowOffset = .zero
        button.layer?.shadowRadius = Metrics.iconGlow / 2
        return button
    }

    /// Shows the button mark that built-ins have for the agent (of several, one that is lit first), and lights the dots
    /// of the subagents its marks name.
    func showMarkButton(_ sid: String) {
        let marks = app.extensions.rowMarks(.agent(sid)), buttons = marks.filter { $0.place == .button }
        showMarkButton(buttons.first { $0.glow != nil } ?? buttons.first, atRest: false)
        family.browsing = marks.reduce(into: Set()) { $0.formUnion($1.lights) }
        family.browsingColor = marks.lazy.compactMap(\.lightColor).first ?? .systemPurple
    }

    /// A project's button mark shows at rest on the project you're in, and on any other under the pointer.
    func showProjectButton(_ id: String) {
        let mark = app.extensions.rowMarks(.project(id)).first { $0.place == .button }
        showMarkButton(mark, atRest: isHere)
        showAdd(hovering)
    }
    /// Whether the row is the project of the workspace on screen.
    private var isHere: Bool {
        guard case .project(let id) = node.kind else { return false }
        return app.worktree(app.workbench.workspaceId)?.repoId == id
    }

    /// The + comes under the pointer. Beside a button that stays, it keeps its room while it's away: coming in, it
    /// pushed that button out from under the pointer and took its click.
    func showAdd(_ on: Bool) {
        add?.isHidden = !on && (markButton.isHidden || !isHere)
        add?.alphaValue = on ? 1 : 0
    }

    private func showMarkButton(_ mark: RowMark?, atRest: Bool) {
        let shown = buttonMark?.symbol
        buttonMark = mark
        markButton.isHidden = mark == nil || !(hovering || atRest)   // else under the pointer, as the other marks
        guard let mark else { return }
        if let symbol = mark.symbol, symbol != shown { markButton.image = .symbol(symbol, size: Metrics.iconSmall) }
        markButton.contentTintColor = mark.tint ?? .secondaryLabelColor
        markButton.layer?.shadowColor = mark.glow?.cgColor
        markButton.layer?.animate(
            "shadowOpacity", to: Float(mark.glow == nil ? 0 : 0.9), duration: Motion.fast, timing: .easeOut)
        markButton.toolTip = mark.tip
        markButton.setAccessibilityLabel(mark.tip)
    }
}
