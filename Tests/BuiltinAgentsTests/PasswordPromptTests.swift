import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

/// While a terminal's program waits for a password, typing there is hidden from other apps and a lock at the pane's top
/// right says so; once the line is sent both go. A terminal made while it waits (shown again after it let go) hides
/// typing too. The lock is made only at the first prompt.
@MainActor @Test func aPasswordPromptLocksThePane() async throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    var s = Session(id: "pw1", cwd: "/", command: "zsh", agent: Session.shellAgent, status: .idle)
    app.upsert(s)
    app.connected = true
    let pane = PaneView(session: s, app: app)
    #expect(pane.lock == nil && pane.ghostty?.hidesTyping == false)
    s.passwordPrompt = true
    app.upsert(s)
    #expect(try await waitFor { pane.lock?.isHidden == false })
    #expect(pane.ghostty?.hidesTyping == true)
    #expect(pane.lock?.label.stringValue == "Typing is hidden from other apps")
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView?.addSubview(pane)
    pane.removeFromSuperview()
    pane.offScreen?.cancel()
    pane.letGo()
    window.contentView?.addSubview(pane)   // a new terminal, attached anew
    #expect(pane.ghostty?.hidesTyping == true)
    s.passwordPrompt = nil
    app.upsert(s)
    #expect(try await waitFor { pane.lock?.isHidden == true })
    #expect(pane.ghostty?.hidesTyping == false)
}
