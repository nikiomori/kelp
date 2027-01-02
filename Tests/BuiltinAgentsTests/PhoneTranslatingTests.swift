import Core
import CorePhone
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

extension OneAtATime {
    /// The phone's switch is the one in the chat's tab, whether that is open or not, and it is saved once the phone has
    /// its answer.
    @Test func aPhoneTurnsAChatsSwitch() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let app = rig.app, main = MainWindowController(app: app)
        defer { withExtendedLifetime(main) {} }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        let chat = try #require(await app.call(SessionCreate(worktreeId: rig.workspace.id, command: "cat"))).id
        app.upsert(try #require(rig.daemon.sessions.existing(chat)?.snapshot))
        func ask(
            on: Bool? = nil, _ texts: [String]? = nil, asks: [AskWords]? = nil
        ) async throws -> JSONValue {
            let event = PhoneTranslateEvent(
                request: UUID().uuidString, session: chat, on: on, texts: texts, asks: asks)
            let clients = rig.daemon.clients
            return try await clients.reply(to: event.request, from: [0], within: 10) { @Sendable in
                clients.notify(event)
            }
        }
        func turn(_ on: Bool) async throws {
            _ = try await ask(on: on)
            let kept = try await rig.client.call(StateGet(prefix: StateKeys.chatTranslated))
            #expect(kept[StateKeys.chatTranslated]?[chat]?.bool == (on ? true : nil))
        }
        try await turn(true)
        #expect(ChatModel.translates(chat, in: app))
        try await turn(false)
        #expect(!ChatModel.translates(chat, in: app))

        app.workbench.focus(session: chat)
        let pane = try #require(SessionTab.of(chat, in: app)?.pane)
        pane.showChat(true)
        try await turn(true)
        let model = try #require(pane.chat?.model)
        #expect(model.translates)

        // What its page shows translated isn't translated again for the phone.
        let fixed = "The queue is fixed now, and all of its tests pass."
        if let reads = model.readsIn {   // this Mac translates
            model.known[reads] = [AttributedString(fixed): "Готово."]
            #expect(try await ask([fixed])["texts"]?[fixed]?.string == "Готово.")
        }
        let russian = Locale.Language(identifier: "ru")
        model.reads = russian
        model.translator = { lines, _ in lines }
        model.known = [russian: [AttributedString(fixed): "Готово."]]
        #expect(ChatTranslation.known(of: chat, in: app) == [AttributedString(fixed): "Готово."])

        // What the chat asks comes back by the words it was asked in, as its card here has it.
        let told = AskTold.of(app), question = "Which of the two should keep the queue?"
        told.reads = russian
        told.translator = { lines, _ in lines.map { AttributedString(String($0.characters).uppercased()) } }
        let made = try await ask(asks: [AskWords(says: [question], answers: ["In memory"])])["texts"]
        #expect(made?[question]?.string == question.uppercased() && made?["In memory"]?.string == "IN MEMORY")
    }
}
