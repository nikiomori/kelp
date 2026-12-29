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

/// What the card shows for each question about a login in the user's password manager, and what its answers do. The
/// field for the master password comes only for a question Kelp's browser asked: the same words on a row, which an
/// agent can write, show no card.
@MainActor @Test func theCardAsksForAPasswordManagersLogin() async throws {
    let app = AppModel(), asks = app.part { LoginAsks() }
    var typed: [String] = [], connected = 0, stopped = 0
    func ask(_ kind: PasswordAsk.Kind, _ users: [String] = [], asksItself: Bool = false) -> LoginAsks.Ask {
        LoginAsks.Ask(
            kind, site: "shop.example", manager: "Bitwarden", users: users, asksItself: asksItself,
            unlock: {
                typed.append($0)
                return "Invalid master password."
            },
            connect: {
                connected += 1
                return false
            }, stopOffering: { stopped += 1 })
    }
    let unlock = ask(.unlock)
    var row = Session(id: "s1", cwd: "/", command: "claude", agent: "claude")
    (row.status, row.summary) = (.waiting, unlock.question)
    app.upsert(row)
    let card = LoginAskCard(app: app, session: "s1")
    #expect(asks.current(row) == nil && card.isHidden)   // an agent's words alone
    card.show(row.summary)
    #expect(card.isHidden)

    func shown<V: NSView>(_ type: V.Type) -> [V] {
        card.allSubviews(of: type).filter { !$0.isHiddenOrHasHiddenAncestor }
    }
    func titles() -> [String] { shown(NSButton.self).map(\.title) }
    func words() -> String { shown(NSTextField.self).map(\.stringValue).joined(separator: "|") }

    card.show(unlock.question, unlock)
    #expect(titles() == ["Not Now", "Unlock"])
    let field = try #require(shown(NSSecureTextField.self).first)
    field.stringValue = "made-up"
    click(try #require(shown(NSButton.self).last))
    #expect(try await waitFor { words().contains("Invalid master password.") })
    #expect(typed == ["made-up"] && field.stringValue.isEmpty)

    // One that asks the user in its own window gets no field here.
    let bare = ask(.unlock, asksItself: true)
    card.show(bare.question, bare)
    #expect(shown(NSSecureTextField.self).isEmpty && !words().contains("Invalid"))
    #expect(titles() == ["Not Now", "Unlock"])
    click(try #require(shown(NSButton.self).last))
    #expect(try await waitFor { typed == ["made-up", ""] && words().contains("Invalid master password.") })

    let pick = ask(.pick, ["robin", "robin+test"])
    asks.asks["s1"] = pick
    card.show(pick.question, pick)
    #expect(shown(NSSecureTextField.self).isEmpty)
    #expect(titles() == ["robin", "robin+test", "Deny", "Always Allow"])
    #expect(words().contains("Let agents sign in to shop.example?") && words().contains("From your Bitwarden."))
    #expect(shown(PrivateView.self).count == 1)   // the names, in a picture of the window an agent takes
    click(shown(NSButton.self)[1])
    click(shown(NSButton.self)[3])
    #expect(asks.asks["s1"]?.picked == "robin+test")

    let own = LoginAsks.Ask(
        .pick, site: "shop.example", manager: nil, users: ["robin", "sam"], asksItself: false, unlock: { _ in nil },
        connect: { false }, stopOffering: {})
    card.show(own.question, own)   // of Kelp's own logins
    #expect(titles() == ["robin", "sam", "Deny", "Always Allow"])
    #expect(words().contains("They never see the password.") && !words().contains("From your"))

    let one = ask(.login, ["robin"])
    card.show(one.question, one)
    #expect(titles() == ["Deny", "Always Allow"] && words().contains("sign in to shop.example as robin?"))

    let offer = ask(.offer)
    card.show(offer.question, offer)
    #expect(titles() == ["Don’t Offer Again", "Not Now", "Connect…"])
    click(shown(NSButton.self)[2])
    #expect(try await waitFor { connected == 1 })
    click(shown(NSButton.self)[0])
    #expect(stopped == 1)
}
