import Agents
import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

/// The agent's row only says a question; the card over its terminal is where the login question is answered. It comes
/// for that question alone and goes when the row asks something else or nothing.
@MainActor @Test func theLoginQuestionIsAnsweredOnACardOverTheAgentsTerminal() {
    let card = LoginAskCard(app: AppModel(), session: "s1")
    let question = AgentSites.question(agent: "Demo Agent", site: "x.com")
    #expect(card.isHidden)
    var asking = Session(cwd: "/", command: "demo")
    (asking.status, asking.summary) = (.waiting, question)
    #expect(asking.asksPermission)   // so the row, the Dock's strip and a notification offer Allow and Deny
    card.show(question)
    #expect(!card.isHidden)
    let password = PasswordAsk.question(site: "shop.example", user: "sam@shop.example")
    #expect(password == "Let agents sign in to shop.example as sam@shop.example?")
    let allow = { card.allSubviews(of: NSButton.self).last?.title }
    #expect(allow() == "Allow")
    card.show(password)
    #expect(!card.isHidden && allow() == "Always Allow")
    asking.summary = password
    #expect(asking.asksPermission)
    for other in ["Allow changing 3 rows of orders in shop?", "On its page: Sign in", ""] {
        card.show(question)
        card.show(other)
        #expect(card.isHidden, "\(other)")
    }
}

/// An agent's first question makes the cards that lie hidden over its pane. The pane beside another keeps its width, in
/// the terminal and in the chat, and the two still share what the window gives them.
@MainActor @Test(arguments: [false, true]) func anAgentsQuestionLeavesItsPaneAsWideAsItWas(chat: Bool) async throws {
    _ = testHome
    let app = AppModel()
    var s = Session(id: "ask\(chat)", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .working)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    let split = EqualizingSplitView(frame: NSRect(x: 0, y: 0, width: 1001, height: 600))
    (split.isVertical, split.dividerStyle) = (true, .thin)
    let window = NSWindow(contentRect: split.frame, styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = split
    for half in [pane, NSView()] {
        half.frame.size = NSSize(width: 500, height: 600)
        split.addArrangedSubview(half)
    }
    if chat { pane.showChat(true) }
    window.layoutIfNeeded()
    (s.status, s.summary) = (.waiting, "Allow editing Sources/App.swift?")
    app.upsert(s)
    #expect(try await waitFor { pane.askCard != nil })
    window.layoutIfNeeded()
    #expect(pane.frame.width == 500)
    window.setContentSize(NSSize(width: 801, height: 600))
    window.layoutIfNeeded()
    #expect(pane.frame.width == 400)
}
