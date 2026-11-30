import Agents
import AppKit
import Core
import DesignKit
import KelpKit

/// The chevron configures the next request without launching a session or needing any files to commit.
final class CommitAgentPicker: NSViewController {
    private weak var source: SourceControlController?
    private let agents: [AgentManifest]
    private var selected: AgentManifest
    private var discovery: Task<Void, Never>?
    let writer = NSPopUpButton(), model = NSPopUpButton()
    private let loading = NSProgressIndicator.small()
    /// The pop-ups' column: wide enough for a provider-qualified model ID.
    private static let choiceWidth: CGFloat = 255

    init(source: SourceControlController, agents: [AgentManifest], selected: AgentManifest) {
        self.source = source
        self.agents = agents
        self.selected = selected
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let agentLabel = String(localized: "Agent"), modelLabel = String(localized: "Model")
        writer.setAccessibilityLabel(agentLabel)
        model.setAccessibilityLabel(modelLabel)
        model.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        loading.isDisplayedWhenStopped = false
        for agent in agents {
            let item = NSMenuItem(title: agent.name, action: nil, keyEquivalent: "")
            item.image = source?.app.catalog.icon(agent.id, size: 16)
            writer.menu?.addItem(item)
        }
        if let index = agents.firstIndex(where: { $0.id == selected.id }) { writer.selectItem(at: index) }
        writer.target = self
        writer.action = #selector(changeAgent)
        model.target = self
        model.action = #selector(changeModel)
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: agentLabel), writer],
            [NSTextField(labelWithString: modelLabel), model]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = Self.choiceWidth
        let edit = TextButton(String(localized: "Edit Commit Prompt…"), target: self, action: #selector(editPrompt))
        let footer = NSStackView(views: [edit, loading])
        let stack = NSStackView(views: [grid, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Metrics.gapWide
        let inset = Metrics.popoverInset
        stack.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        view = stack
        loadModels()
        preferredContentSize = stack.fittingSize
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        discovery?.cancel()
    }

    @objc private func changeAgent() {
        guard agents.indices.contains(writer.indexOfSelectedItem) else { return }
        selected = agents[writer.indexOfSelectedItem]
        source?.chooseCommitWriter(selected, model: source?.model(for: selected))
        loadModels()
    }

    private func loadModels() {
        discovery?.cancel()
        showModels(selected.models)
        guard selected.modelFlag != nil, let source else {
            loading.stopAnimation(nil)
            return
        }
        loading.startAnimation(nil)
        discovery = Task { [weak self, app = source.app, wid = source.worktreeId, selected] in
            let models = await app.quiet(AgentsModels(agent: selected.id, worktreeId: wid)) ?? []
            guard !Task.isCancelled, let self else { return }
            loading.stopAnimation(nil)
            if !models.isEmpty { showModels(models) }
        }
    }

    private func showModels(_ names: [String]) {
        model.removeAllItems()
        model.addItem(withTitle: String(localized: "Default Model"))
        model.isEnabled = selected.modelFlag != nil
        guard model.isEnabled else { return }
        let chosen = source?.model(for: selected)
        // A saved ID can still work even when the CLI cannot enumerate it (or its account is offline).
        func add(_ name: String) {
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            item.representedObject = name
            model.menu?.addItem(item)
            if name == chosen { model.select(item) }
        }
        if let chosen, !names.contains(chosen) { add(chosen) }
        names.forEach(add)
        model.menu?.addItem(.separator())
        let other = NSMenuItem(title: String(localized: "Enter Model ID…"), action: nil, keyEquivalent: "")
        other.tag = -1
        model.menu?.addItem(other)
    }

    @objc private func changeModel() {
        guard let item = model.selectedItem, let source else { return }
        if item.tag == -1 {
            let initial = source.model(for: selected) ?? ""
            source.agentUI.picker?.performClose(nil)
            Task { [selected] in
                guard
                    let id = await prompt(
                        String(localized: "Model ID"), selected.name, initial: initial,
                        action: String(localized: "Save"))
                else { return }
                source.chooseCommitWriter(selected, model: id.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } else {
            source.chooseCommitWriter(selected, model: item.representedObject as? String)
        }
    }

    @objc private func editPrompt() {
        source?.agentUI.picker?.performClose(nil)
        source?.editCommitPrompt()
    }
}
