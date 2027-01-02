import Agents
import AppKit
import Testing

@testable import AppTestKit
@testable import BuiltinGit
@_spi(Window) @testable import KelpKit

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

/// The message's placeholder draws its word where the same word lands once typed, so the first key doesn't move it.
/// It stood a point lower, on a top typed in by hand.
@MainActor @Test func typingIntoTheMessageLeavesThePlaceholdersWordWhereItWas() throws {
    let source = SourceControlController(app: AppModel(builtins: []))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 320, height: 700), styleMask: [.titled], backing: .buffered, defer: true)
    defer { withExtendedLifetime(window) {} }
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = source.view
    let box = try #require(source.message.enclosingScrollView?.superview)
    /// The top-left corner, in points, of the bright ink in the field: the word, placeholder or typed.
    @MainActor func word() throws -> NSPoint {
        box.layoutSubtreeIfNeeded()
        let rep = try #require(box.bitmapImageRepForCachingDisplay(in: box.bounds))
        box.cacheDisplay(in: box.bounds, to: rep)
        var corner = (x: Int.max, y: Int.max)
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide / 2 {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                // The field's fill is see-through, so its ink is measured over the dark ground it stands on.
                let ink = (c.redComponent + c.greenComponent + c.blueComponent) * c.alphaComponent
                guard ink + 0.35 * (1 - c.alphaComponent) > 1.1 else { continue }
                corner = (min(corner.x, x), min(corner.y, y))
            }
        }
        let scale = CGFloat(rep.pixelsWide) / box.bounds.width
        return NSPoint(x: CGFloat(corner.x) / scale, y: CGFloat(corner.y) / scale)
    }
    source.placeholder.stringValue = "Message"
    source.placeholder.isHidden = false
    let waiting = try word()
    source.message.string = "Message"
    source.placeholder.isHidden = true
    #expect(try word() == waiting)
}
