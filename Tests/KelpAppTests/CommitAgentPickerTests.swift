import Agents
import AppKit
import Testing

@testable import BuiltinGit

extension OneAtATime {
    @Test func commitWriterRemembersEachModelWithoutStartingAnAgent() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let source = SourceControlController(app: rig.app)
        rig.show(source, 320, 700)
        let prefix = UUID().uuidString
        let writer = AgentManifest(
            id: prefix, name: "Review", command: "review", modelFlag: "--model", models: ["fast"])
        let fixed = AgentManifest(id: prefix + "-fixed", name: "Fixed", command: "fixed")
        let defaults = UserDefaults.standard, previous = defaults.object(forKey: "scm.commitAgent")
        defer {
            defaults.set(previous, forKey: "scm.commitAgent")
            for agent in [writer, fixed] { defaults.removeObject(forKey: "scm.commitModel.\(agent.id)") }
        }
        defaults.set("local/small", forKey: "scm.commitModel.\(writer.id)")
        let picker = CommitAgentPicker(source: source, agents: [writer, fixed], selected: writer)
        rig.show(picker, 340, 110)
        func choose(_ control: NSPopUpButton, _ index: Int) {
            control.selectItem(at: index)
            _ = control.sendAction(control.action, to: control.target)
        }
        #expect(picker.model.titleOfSelectedItem == "local/small")   // saved, not in suggestions
        if let folder = ProcessInfo.processInfo.environment["KELP_SHOT"] {
            let view = picker.view
            view.layoutSubtreeIfNeeded()
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let png = try #require(image.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("commit-writer.png"))
        }
        choose(picker.model, picker.model.indexOfItem(withTitle: "fast"))
        choose(picker.writer, 1)
        #expect(!picker.model.isEnabled)
        choose(picker.writer, 0)
        #expect(picker.model.titleOfSelectedItem == "fast")
        #expect(defaults.string(forKey: "scm.commitAgent") == writer.id)
        choose(picker.model, 0)   // explicit Default, not the first model
        #expect(source.model(for: writer) == nil)
        #expect(source.agentCommits.isEmpty)
    }
}
