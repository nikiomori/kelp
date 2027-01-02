import Agents
import AppKit
import Core
import SwiftUI
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

@MainActor private func ended(_ code: Int, _ summary: String, tmux: String? = nil) -> ChatModel {
    let app = BareApp().app
    var session = Session(id: "a", worktreeId: "w", cwd: "/p", command: "grok", agent: "grok", status: .exited)
    (session.exitCode, session.summary, session.tmux) = (code, summary, tmux)
    app.sessions = [session]
    return ChatModel(id: "a", app: app)
}

/// A chat says why its agent ended in the agent's words: none when it said none, or when a signal crashed it, whose row
/// still says what came before. One that ended well or was stopped, or whose host is out of reach, didn't fail.
@MainActor
@Test(
    arguments: [
        (1, "error: no such session", nil, "error: no such session"), (3, ExitReason.unsaid(3), nil, ""),
        (139, "The queue is fixed.", nil, ""), (0, "The queue is fixed.", nil, nil), (143, "", nil, nil),
        (1, ExitReason.unsaid(1), "kelp-1", nil)
    ] as [(Int, String, String?, String?)])
func aChatSaysWhyItsAgentEnded(code: Int, summary: String, tmux: String?, said: String?) {
    #expect(ended(code, summary, tmux: tmux).ended == said)
}

/// The reason stands in place of the question an empty chat asks, and under what was said in any other, with the way to
/// the terminal. Without one, a chat with words in it leaves it to the bar.
@MainActor @Test(arguments: [false, true]) func theReasonShowsInTheChat(talked: Bool) {
    func turnsToTheTerminal(_ code: Int, _ summary: String) -> Bool {
        let model = ended(code, summary)
        var shown = false
        model.showTerminal = { _ in shown = true }
        let turns = [SessionConversation.Turn(id: "q", role: .user, text: "Look at the queue")]
        model.show(.init(turns: talked ? turns : [], more: false, known: talked))
        let view = NSHostingView(
            rootView: ChatView(
                model: model, watched: Watched(.conversation, in: model.app), field: ChatField.Handle()
            ).frame(width: 600, height: 400))
        view.layoutSubtreeIfNeeded()
        spoken(in: view).first { $0.spokenWords == "Show Terminal" }?.spokenPress()
        return shown
    }
    #expect(turnsToTheTerminal(1, "error: no such session"))
    #expect(turnsToTheTerminal(1, ExitReason.unsaid(1)) == !talked)
    #expect(!turnsToTheTerminal(0, ""))
}

/// A chat that turns to its terminal, for a screen or an error only that shows, is the only one: the next chat opens in
/// the view the user chose.
@MainActor @Test func turningToTheTerminalIsForOneChat() {
    let app = BareApp().app
    let chats = ["a", "b"].map { Session(id: $0, worktreeId: "w", cwd: "/tmp", command: "claude", agent: "claude") }
    app.sessions = chats
    let views = ChatViews(app: app), pane = PaneView(session: chats[0], app: app)
    pane.chooseChat(true)
    pane.chat?.model.showTerminal(false)
    #expect(pane.chat == nil && !views.isChat(chats[0]) && views.isChat(chats[1]))
    pane.chooseChat(false)
    #expect(!views.isChat(chats[1]))
}
