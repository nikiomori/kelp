import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private func chat(_ id: String, in workspace: String, at: TimeInterval, allows: String? = "npm test commands")
    -> Session
{
    var s = Session(id: id, worktreeId: workspace, cwd: "/", command: "claude", agent: "claude", status: .waiting)
    s.summary = "Allow npm test?"
    s.allowsForSession = allows
    s.statusAt = Date(timeIntervalSince1970: at)
    return s
}

/// A permission whose agent offers to stop asking gets This Session on its banner, between Allow and Deny; any other
/// permission keeps Allow and Deny.
@MainActor @Test func aBannerOffersThisSessionWhenTheAgentDoes() {
    #expect(Notifier.category(chat("a", in: "w", at: 0)) == Notifier.sessionCategory)
    #expect(Notifier.category(chat("a", in: "w", at: 0, allows: nil)) == "permission")
}

/// What This Session allows is said in the user's language, in each form kelpd words it (`Hooks.allowsForSession`). A
/// command allowed just as it is may hold any words, so then all of it stays as it came.
@MainActor
@Test(
    arguments: [
        ("npm test commands", ["npm test commands"]),
        ("every edit and files in ~/a, ~/b", ["every edit", "files in ~/a, ~/b"]),
        (
            "git add commands, every use of github: create_issue and pages on x.com and every edit",
            ["git add commands", "every use of github: create_issue", "pages on x.com", "every edit"]
        ),
        ("npm test", nil), ("echo salt and pepper commands and every edit", nil)
    ] as [(String, [String]?)])
func thisSessionSaysWhatItAllows(words: String, parts: [String]?) {
    let said = StripModel.forSession(chat("a", in: "w", at: 0, allows: words))
    #expect(said == parts?.formatted(.list(type: .and)) ?? words)
}

extension OneAtATime {
    /// The card offers This Session (⌥↩) between Deny and Allow, says above them what it allows, and arms it as it
    /// arms Allow, so a click meant for something else allows nothing. A click answers the chat. The card for chats
    /// asking the same has Allow All alone.
    @Test func theCardOffersThisSessionWhenTheAgentDoes() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let app = rig.app, here = AnswerHere(app), w = rig.workspace.id
        app.sessions = [chat("a", in: w, at: 1)]
        #expect(here.open(app.sessions[0], at: .pane(.zero)))
        let card = try #require(here.card)
        let kept = try #require(card.thisSession)
        #expect(!kept.isEnabled)
        try await waitFor { kept.isEnabled && card.allow?.isEnabled == true }
        #expect(kept.quietKey?.key == "\r" && kept.quietKey?.modifiers == .option && kept.keyEquivalent.isEmpty)
        let footer = card.footer(.permission, armed: true).subviews.compactMap { ($0 as? NSButton)?.title }
        #expect(footer.suffix(3) == ["Deny", "This Session", "Allow"])
        let said = card.body(app.sessions[0], .permission).compactMap { ($0 as? NSTextField)?.stringValue }
        #expect(said.contains("This Session allows npm test commands until this chat ends."))
        // ⌥↩ answers This Session; Allow, whose key is ↩, leaves it alone.
        let optionReturn = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0, windowNumber: 0, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(card.allow?.performKeyEquivalent(with: optionReturn) == false)
        #expect(kept.performKeyEquivalent(with: optionReturn))
        try await waitFor { here.card == nil }   // answered

        app.sessions = [chat("c", in: w, at: 3), chat("d", in: w, at: 4)]   // a was answered
        #expect(here.open(app.sessions[0], at: .pane(.zero)))
        let group = try #require(here.card)
        #expect(group.isGroup && group.thisSession == nil && group.forSession == nil)
        try await goAway(here)
    }
}

/// Closes the card and waits until its panel has faded out, so a test after it doesn't find it on screen.
@MainActor private func goAway(_ here: AnswerHere) async throws {
    here.close()
    try await waitFor { !NSApp.windows.contains { $0 is StripPanel && $0.isVisible } }
}
