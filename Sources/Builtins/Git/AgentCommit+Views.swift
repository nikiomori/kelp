import AppKit
import Core
import DesignKit
import KelpKit

/// What the Message field shows of the agent writing the commit. The agent's logo and chevron sit in the field's
/// corner, a line replaces the text while the agent reads, words go under the field after, and the plan goes over the
/// button.
@MainActor
final class AgentCommitControls {
    let logo: IconButton
    let chevron: IconButton
    let picker = NSPopover()
    let corner: NSStackView
    let mark = StatusMark(.row)
    let working = NSTextField(labelWithString: "")
    let work: NSStackView
    let noteLogo = NSImageView()
    let noteText = NSTextField(labelWithString: "")
    let again: PointerButton
    /// Opens the agent's tab, while the agent waits for an answer there.
    let watch: PointerButton
    let note: NSStackView
    let plan = CommitPlanView()
    /// The plan the cards were made from. A message typed into a card updates the plan without making the cards again.
    var shown: CommitPlan?

    init(_ controller: SourceControlController) {
        logo = IconButton(nil, tip: "", target: controller, action: #selector(SourceControlController.askLastAgent))
        chevron = IconButton(
            .symbol("chevron.down"), tip: String(localized: "Commit Agent and Prompt"), target: controller,
            action: #selector(SourceControlController.agentMenu))
        chevron.symbolConfiguration = .chrome(Metrics.iconTiny)
        corner = NSStackView(views: [logo, chevron])
        corner.spacing = 0
        working.font = .ui(TextSize.body)
        working.textColor = .secondaryLabelColor
        working.lineBreakMode = .byTruncatingTail
        working.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        watch = Self.link(String(localized: "Show"), controller, #selector(SourceControlController.showAgentSession))
        let stop = IconButton(
            .symbol("stop.fill"), tip: String(localized: "Stop"), target: controller,
            action: #selector(SourceControlController.stopAgentCommit))
        work = NSStackView(views: [mark, working, NSView(), watch, stop])
        work.spacing = Metrics.gap
        noteLogo.imageScaling = .scaleProportionallyDown
        noteLogo.widthAnchor.constraint(equalToConstant: 12).isActive = true
        noteLogo.heightAnchor.constraint(equalToConstant: 12).isActive = true
        noteText.font = .ui(TextSize.caption)
        noteText.textColor = .secondaryLabelColor
        noteText.lineBreakMode = .byTruncatingTail
        noteText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        again = Self.link(
            String(localized: "Ask Again"), controller, #selector(SourceControlController.askAgainForCommits))
        note = NSStackView(views: [noteLogo, noteText, again])
        note.spacing = Metrics.gap
        plan.onEdit = { [weak controller] i, text in
            guard let controller, let wid = controller.worktreeId,
                controller.plans[wid]?.commits.indices.contains(i) == true
            else { return }
            controller.plans[wid]?.commits[i].message = text
            controller.agentUI.shown = controller.plans[wid]
        }
        plan.onRemove = { [weak controller] i in controller?.editPlan { $0.commits.remove(at: i) } }
        plan.onAskAgain = { [weak controller] in controller?.askAgainForCommits() }
        plan.onDiscard = { [weak controller] in controller?.discardPlan() }
        plan.onCommit = { [weak controller] in controller?.makeCommits(push: false) }
    }

    /// A word that acts, on the grey plate every worded button in the window has: a bare word isn't a button.
    private static func link(_ title: String, _ target: AnyObject, _ action: Selector) -> PointerButton {
        TextButton(title, target: target, action: action)
    }
}

extension SourceControlController {
    /// Shows the field, the words and the plan as the agent and plan of `worktreeId` stand.
    func showAgentCommit() {
        let ui = agentUI, wid = worktreeId ?? ""
        let run = agentCommits[wid], plan = plans[wid], note = notes[wid]
        let icon = app.catalog.icon(run?.agentId ?? note?.agentId ?? lastAgent?.id, size: Metrics.tileRow)
        ui.logo.image = app.catalog.icon(lastAgent?.id, size: Metrics.tileRow)
        ui.logo.toolTip = lastAgent.map { String(localized: "Write the commit with \($0.name) (⌥⌘↩)") }
        messageField?.isHidden = plan != nil
        messageScroll?.isHidden = run != nil
        placeholder.isHidden = run != nil || !message.string.isEmpty
        ui.corner.isHidden = run != nil || commitAgentsEmpty
        message.corner = ui.corner.isHidden ? 0 : ui.corner.fittingSize.width + Metrics.gap
        ui.work.isHidden = run == nil
        if let run {
            ui.mark.status = run.status == .waiting ? .waiting : .working
            if let session = run.session.flatMap(app.session) { ui.mark.follow(session) }   // its ring, as everywhere
            ui.watch.isHidden = run.status != .waiting
            ui.working.stringValue =
                run.status == .waiting
                ? String(localized: "\(run.agent) needs your answer")
                : String(localized: "\(run.agent) is reading \(run.files) files…")
        }
        ui.note.isHidden = note == nil || run != nil || plan != nil
        if let note {
            ui.noteLogo.image = icon
            ui.noteText.stringValue = note.text
        }
        ui.plan.isHidden = plan == nil
        if plan != ui.shown {
            ui.shown = plan
            if let plan { ui.plan.show(plan, logo: icon) }
            rebuildChanges()   // the rows show their commit numbers
        }
        updateCommitButton()
    }

    private var commitAgentsEmpty: Bool { lastAgent == nil }
}
