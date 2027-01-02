import AppKit
import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// The menus of model, effort and mode of the agents that Kelp's plugin in them changes (`PluginTuning`).

private func session(_ agent: String, _ status: AgentStatus = .idle) -> Session {
    Session(id: "a", worktreeId: "w", cwd: "/p", command: agent, agent: agent, status: status)
}

extension OneAtATime {
    /// OpenCode and Kilo take a change as they run (`ChatSetup.takes`), and say what they run with by the names in their
    /// terminal. A new model keeps the effort if it has it too. What Kelp's plugin lists is read each time.
    @Test func anAgentThatTakesAChangeHasItsOwnMenus() async {
        _ = NSApplication.shared   // the banner of a pick that fails: Kelp's service is away
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [session("opencode")]
        func runs(_ setup: ChatSetup, takes: Bool = true) {
            var setup = setup
            setup.takes = takes ? true : nil
            model.changing = nil
            model.show(.init(turns: [], more: false, known: true, setup: setup))
        }
        let offers = SessionOffers.Offers(
            models: [
                .init(id: "x/alpha", name: "Alpha", efforts: ["default", "low", "high"]),
                .init(id: "x/beta", name: "Beta", efforts: ["default", "high"]),
                .init(id: "x/gamma", name: "Gamma", efforts: [])
            ], modes: [.manual, .plan])
        app.part { ChatOffers() }.byPlace[model.place] = offers
        runs(ChatSetup(model: "Alpha", mode: .plan), takes: false)
        #expect(!model.canTune)
        #expect(await model.offers() == offers)
        runs(ChatSetup(model: "Alpha", mode: .plan))
        #expect(model.canChoose)
        model.asked = Task { offers }
        #expect(await model.offers() == .init())   // asked anew

        var line: ChatSetupLine { ChatSetupLine(model: model, setup: model.setup ?? ChatSetup()) }
        func said(_ rows: [ChoiceMenu.Row]) -> [String] { rows.map { $0.title + ($0.now ? " Now" : "") } }
        #expect(said(line.modes(offers)) == ["Build", "Plan Now"])
        #expect(said(line.efforts(offers)) == ["Default Now", "Low", "High"])
        line.efforts(offers)[2].act()
        #expect(model.setup == ChatSetup(model: "Alpha", effort: "high", mode: .plan) && model.reopening == nil)
        line.models(offers)[1].act()
        #expect(model.setup == ChatSetup(model: "Beta", effort: "high", mode: .plan))
        line.models(offers)[2].act()
        #expect(model.setup == ChatSetup(model: "Gamma", mode: .plan) && line.efforts(offers).isEmpty)
        var own = ChatSetup(model: "Alpha")
        own.modeName = "My Reviewer"
        runs(own)
        line.models(offers)[1].act()
        #expect(model.setup?.modeName == "My Reviewer" && said(line.modes(offers)) == ["Build", "Plan"])
    }

    /// Kilo takes it with the next message, which is said while it works. A chat that sleeps takes it as it wakes. One
    /// made before the turn began (`began` seconds later) went with the message that began it.
    @Test(
        arguments: [
            (.working, nil, "Your next message goes with Beta, Plan."),
            (.waiting, nil, "Your next message goes with Beta, Plan."),
            (.working, -0.3, "Your next message goes with Beta, Plan."), (.working, 0.1, nil), (.waiting, 0.1, nil),
            (.done, nil, nil), (.paused, nil, nil)
        ] as [(AgentStatus, TimeInterval?, String?)])
    func aChoiceComesWithTheNextMessage(status: AgentStatus, began: TimeInterval?, says: String?) {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), picked = Date()
        var chat = session("kilo", status)
        chat.turnAt = began.map { picked + $0 }
        app.sessions = [chat]
        var setup = ChatSetup(model: "Alpha", effort: "high", mode: .manual)
        (setup.takes, setup.next) = (true, ChatChoice(model: "Beta", effort: "default", mode: .plan, at: picked))
        model.show(.init(turns: [], more: false, known: true, setup: setup))
        #expect(model.setup == ChatSetup(model: "Beta", mode: .plan))
        #expect(model.reopening == says && model.canChoose)
    }
}
