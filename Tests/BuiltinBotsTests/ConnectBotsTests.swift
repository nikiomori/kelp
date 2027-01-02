import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBots
@_spi(Window) @testable import KelpKit

// The window that helps with OpenBot's switch, which stays over OpenBot.

private let ada = Bot(id: "ada", name: "Ada"), juno = Bot(id: "juno", name: "Juno")

/// The window on screen, with OpenBot running and neither bot let in, and the words and buttons it has.
@MainActor private struct Rig {
    let app = BareApp().app, connect: ConnectBots
    init(patience: TimeInterval = 60, running: Bool = true) {
        connect = ConnectBots(app: app)
        connect.isRunning = { running }
        connect.patience = patience
        app.land(BotsEvent(bots: [], open: false, others: [ada, juno]))
        connect.show()
    }
    func all<View: NSView>(_: View.Type) -> [View] {
        func under(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(under) }
        return (connect.panel?.contentView).map(under)?.compactMap { $0 as? View } ?? []
    }
    var words: [String] { all(NSTextField.self).map(\.stringValue) }
    var buttons: [String] { all(TextButton.self).map(\.title) }
    func close() { connect.panel?.orderOut(nil) }
}

// Other tests look for the floating panel on screen: one at a time.
extension OneAtATime {
    @Test func itFollowsABotTillItIsIn() async throws {
        let rig = Rig()
        defer { rig.close() }
        #expect(rig.buttons == ["Open", "Open", "Hide", "Done"] && !rig.words.contains("Waiting…"))
        rig.connect.follow(juno)
        #expect(rig.connect.step(of: juno) == .waiting && rig.connect.step(of: ada) == .open)
        #expect(rig.words.contains("Turn on Local scripts") && rig.buttons == ["Open", "Hide", "Done"])
        let tall = rig.connect.panel?.frame.height ?? 0
        // Its switch is on: OpenBot opens its door a moment later.
        rig.app.land(BotsEvent(bots: [juno], open: false, others: [ada]))
        try await waitFor { !rig.words.contains("Turn on Local scripts") }
        #expect(rig.connect.step(of: juno) == .waiting)
        rig.app.land(BotsEvent(bots: [juno], open: true, others: [ada]))
        try await waitFor { rig.words.contains("✓ Connected") }
        #expect(rig.buttons == ["Open", "Done"])   // Hide was for who wants none
        #expect((rig.connect.panel?.frame.height ?? 0) < tall)
        // No row moved, though OpenBot's answer now has Juno first.
        #expect(rig.words.filter { [ada.name, juno.name].contains($0) } == ["Ada", "Juno"])
    }

    /// A switch that is on while OpenBot runs without answering is said, once it had its time. A closed OpenBot is
    /// started by the first message, so nothing is wrong then.
    @Test(arguments: [
        (true, 0.0, ConnectBots.Step.silent), (true, 60, .waiting), (false, 0, .connected)
    ]) func anOpenBotThatDoesntAnswer(running: Bool, patience: TimeInterval, step: ConnectBots.Step) async throws {
        let rig = Rig(patience: patience, running: running)
        defer { rig.close() }
        rig.app.land(BotsEvent(bots: [ada], open: false, others: [juno]))
        try await waitFor { rig.buttons.contains("Hide") == false }   // it heard of it
        try await waitFor {
            rig.connect.step(of: ada) == step && rig.buttons.contains("Restart OpenBot") == (step == .silent)
        }
    }

    /// Many bots scroll, and the window stays on the screen.
    @Test func manyBotsScroll() async throws {
        let rig = Rig()
        defer { rig.close() }
        let many = (0..<40).map { Bot(id: "\($0)", name: "Bot \($0)") }
        rig.app.land(BotsEvent(bots: [], open: false, others: many))
        try await waitFor { rig.all(NSScrollView.self).count == 1 }
        #expect(try #require(rig.connect.panel).frame.height < 480)
    }

    /// Its first click works while OpenBot has the keys, and Escape closes it.
    @Test func itWorksOverAnotherApp() throws {
        let rig = Rig()
        defer { rig.close() }
        let panel = try #require(rig.connect.panel)
        #expect(panel.styleMask.contains(.nonactivatingPanel) && panel.level == .floating && !panel.hidesOnDeactivate)
        #expect(rig.all(TextButton.self).allSatisfy { $0.acceptsFirstMouse(for: nil) })
        #expect(!TextButton("In a window").acceptsFirstMouse(for: nil))
        panel.cancelOperation(nil)
        #expect(!panel.isVisible || panel.isGoingAway)
    }

    /// Hide takes the offer out of the sidebar.
    @Test func hideTakesTheOfferAway() throws {
        let rig = Rig()
        defer { rig.close() }
        #expect(rig.app.settings[SettingKeys.botsInSidebar])
        click(try #require(rig.all(TextButton.self).first { $0.title == "Hide" }))
        #expect(!rig.app.settings[SettingKeys.botsInSidebar])
    }
}
