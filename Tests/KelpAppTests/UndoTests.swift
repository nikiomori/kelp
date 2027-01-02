import AppKit
import Core
import SwiftUI
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinGit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// ⌘Z where words are typed. The steps are the field's or the page's own: one that the window still had for a field that
// is gone would end the process, and Kelp with every chat in it.

private let undo = Selector(("undo:")), redo = Selector(("redo:"))

/// A window that counts as the one in front, without being shown.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
@MainActor private func hosting(_ view: NSView) -> NSWindow {
    let window = KeyWindow(
        contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .titled, backing: .buffered, defer: true)
    window.contentView = view
    window.layoutIfNeeded()
    return window
}
@MainActor private func text(in view: NSView) -> NSTextView? {
    view as? NSTextView ?? view.subviews.compactMap { text(in: $0) }.first
}

enum WhereTyped: CaseIterable { case startPage, message, changedMessage, commitMessage }

@MainActor @Test(arguments: WhereTyped.allCases)
func whatIsTypedIsTakenBackInItsFieldAlone(place: WhereTyped) async throws {
    _ = testHome
    let known = KnownAgents(["claude"]), app = AppModel(builtins: [Builtins.agents])
    let model = ChatModel(id: "s", app: app)
    app.extensions.reload()
    #expect(app.catalog.installed.contains { $0.id == "claude" })   // read here; the start page's field is for it
    known.end()
    let commit = CommitMessageTab(uri: CommitMessageTab.uri("w"), app: app)
    let view: NSView =
        switch place {
        case .startPage: StartView(app: app, worktree: Worktree(id: "w", repoId: "r", branch: "main", path: "/tmp"))
        case .message: StartPrompt(placeholder: "", accessibilityLabel: "Message")
        case .changedMessage:
            NSHostingView(
                rootView: ChatEditField(
                    model: model, handle: .init(), main: .init(), picker: ChatPicker(model: model, edits: true)))
        case .commitMessage: commit.view
        }
    let window = hosting(view), field = try #require(text(in: view)), windows = try #require(window.undoManager)
    if place == .commitMessage { #expect(try await waitFor { !field.string.isEmpty }) }   // its "#" lines are there
    let before = field.string
    window.makeFirstResponder(field)
    field.insertText("Fix it", replacementRange: NSRange(location: 0, length: 0))
    try #require(field.string == "Fix it" + before && !windows.canUndo)

    window.perform(undo, with: nil)   // as the menu's ⌘Z
    #expect(field.string == before)
    window.perform(redo, with: nil)
    #expect(field.string == "Fix it" + before)

    window.contentView = NSView()   // the tab is closed, the message was changed or left
    #expect(!windows.canUndo && !windows.canRedo)
}

/// Kelp empties the commit's message once it is committed, and puts another there with another workspace. ⌘Z then has
/// nothing: it brought back pieces of the words before, or failed.
@MainActor @Test(arguments: ["", "Another message, longer than the one before"])
func aCommitMessagePutThereStartsAnew(now: String) throws {
    let field = CommitTextView()
    field.plain(font: .systemFont(ofSize: 12), inset: .zero)
    let window = hosting(field), steps = try #require(field.undoManager)
    window.makeFirstResponder(field)
    field.insertText("Fix the upload", replacementRange: field.selectedRange())
    #expect(steps.canUndo)
    field.string = now
    try #require(!steps.canUndo)
    window.perform(undo, with: nil)
    #expect(field.string == now)
}

/// A page's too, whoever made its web view: the menu says what it takes back, and the window has none of it.
@MainActor @Test(.timeLimit(minutes: 2)) func whatIsTypedOnAPageIsTakenBackThereAlone() async throws {
    let web = WKWebView(frame: .zero, configuration: .pooled()), window = hosting(web)
    func words() async throws -> String? {
        try await web.evaluateJavaScript("document.getElementById('field')?.value ?? '-'") as? String
    }
    web.loadHTMLString("<textarea id=field></textarea>", baseURL: nil)
    #expect(try await waitFor(40) { try await words() == "" })
    window.makeFirstResponder(web)
    _ = try await web.evaluateJavaScript("document.getElementById('field').focus()")
    let item = NSMenuItem(title: "Undo", action: undo, keyEquivalent: "z")
    #expect(!web.validateMenuItem(item) && item.title == "Undo")

    let keys = try #require(web as NSResponder as? any NSTextInputClient)
    keys.insertText("Fix it", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(try await waitFor { web.undoManager?.canUndo == true })
    let windows = try #require(window.undoManager)
    try #require(!windows.canUndo)
    #expect(web.validateMenuItem(item) && item.title == "Undo Typing")
    #expect(web.tryToPerform(undo, with: item))
    #expect(try await waitFor { try await words() == "" })
    #expect(web.tryToPerform(redo, with: item))
    #expect(try await waitFor { try await words() == "Fix it" })
}
