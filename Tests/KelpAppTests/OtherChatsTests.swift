import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

// With several chats side by side, the controls of the ones you aren't in stand in fainter ink.

/// A chat, or something else, with a control in its strip.
@MainActor private final class Stand: SwitchingTab {
    let uri: String, isChat: Bool, view = NSView()
    var isOther = false
    let control: TabControl? = TabControl(wide: NSView(), narrow: NSView())
    var title: String { uri }
    var icon: NSImage? { nil }
    init(_ uri: String) { (self.uri, isChat) = (uri, uri.hasPrefix("talk")) }
    func focus() {}
    func close() async -> Bool { true }
}

/// The panes with a chat you aren't in are the fainter ones, whichever pane you go to. A page beside the chats with the
/// keys changes nothing, and another kind of tab keeps its strip.
@MainActor @Test func theChatsYouAreNotInAreFainter() async throws {
    _ = testHome
    let stands = Builtin("test.others", "Stands", "", icon: "doc") { _ in
        Contributions(tabs: [TabProvider(schemes: ["talk", "file"]) { Stand($0) }])
    }
    let app = AppModel(builtins: Builtins.all + [stands])
    app.extensions.reload()
    var layout = WorkspaceLayout(), panes: [String] = []
    for uri in ["talk:1", "talk:2", "file:3"] {
        panes.append(layout.newGroup(beside: panes.last, vertical: true))
        layout.add(uri, to: panes.last)
    }
    layout.manual = true
    app.workbench.layouts["w"] = layout
    let area = EditorArea(app: app, workspaceId: "w")
    func fainter(in pane: Int, keys: Bool = false) throws -> [Bool] {
        area.layout.focused = panes[pane]
        app.workbench.webHasKeys = keys
        return try panes.map {
            area.refreshGroup($0)
            let strip = try #require(area.groupViews[$0]?.strip), control = try #require(strip.control)
            let tab = try #require(area.layout.groups[$0]?.selectedTab.flatMap(area.content) as? Stand)
            #expect(strip.isOther == tab.isOther)
            #expect((control.wide.alphaValue < 1) == tab.isOther && strip.zoom.alphaValue == 1)
            return tab.isOther
        }
    }
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1200, height: 600), styleMask: [.titled], backing: .buffered,
        defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = area.view
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    area.render()
    #expect(try await waitFor { panes.allSatisfy { area.groupViews[$0]?.strip.control != nil } })
    #expect(try fainter(in: 0) == [false, true, false])
    #expect(try fainter(in: 1) == [true, false, false])
    #expect(try fainter(in: 1, keys: true) == [true, false, false])
    #expect(try fainter(in: 2) == [true, true, false])
}

extension OneAtATime {
    /// The mode and the model are fainter there; how full the context is stays as it was.
    @Test(arguments: [(false, 1.0, 1.0), (true, InkShade.other.rawValue, 1.0)])
    func theRingStaysInFullInk(isOther: Bool, model ink: Double, ring: Double) throws {
        let app = BareApp().app
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .idle)]
        let model = ChatModel(id: "a", app: app)
        model.isOther = isOther
        func darkest(_ setup: ChatSetup) throws -> Double {
            let host = NSHostingView(rootView: ChatSetupLine(model: model, setup: setup).padding(4))
            host.frame.size = host.fittingSize
            host.layoutSubtreeIfNeeded()
            let map = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: map)
            return (0..<map.pixelsWide).flatMap { x in
                (0..<map.pixelsHigh).map { map.colorAt(x: x, y: $0).map { Double($0.alphaComponent) } ?? 0 }
            }.max() ?? 0
        }
        func share(_ setup: ChatSetup) throws -> Double {
            let now = try darkest(setup)
            model.isOther = false
            defer { model.isOther = isOther }
            return now / (try darkest(setup))
        }
        #expect(abs(try share(ChatSetup(model: "claude-opus-5-6", effort: "high")) - ink) < 0.05)
        #expect(abs(try share(ChatSetup(context: .init(used: 9, window: 10))) - ring) < 0.05)
    }
}
