import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinAgents
@testable import KelpKit

/// A window that counts as the one in front, without being shown.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

extension OneAtATime {
    /// Copy Link on a chat, pasted into another, lets that one read it. The same text put on the clipboard by anything
    /// else gives nothing. ⌘-click on the link shows the chat, and its name while ⌘ is held.
    @Test func aChatsLinkPastedIntoAnotherGivesItThatChat() async throws {
        _ = NSApplication.shared
        let rig = try await AppRig(files: ["a.txt": "a\n"])
        let app = rig.app, main = MainWindowController(app: rig.app)
        defer {
            withExtendedLifetime(main) {}
            rig.done()
        }
        app.extensions.reload()
        main.showWorkspace(rig.workspace.id)
        var made: [Session] = []
        for title in ["Sync retries", "Settings page", "Release notes"] {
            let create = SessionCreate(worktreeId: rig.workspace.id, command: "cat", title: title)
            let session = try #require(await app.call(create))
            app.upsert(session)
            made.append(session)
        }
        let chat = made[0], reader = made[1]
        func given() async throws -> [String]? {
            try #require(await app.call(SessionList())).first { $0.id == reader.id }?.given
        }
        let menu = NSMenu()
        AgentActions(app).addSessionItems(to: menu, chat.id)
        let titles = menu.items.map(\.title), link = try #require(titles.firstIndex(of: "Copy Link"))
        #expect(titles[link + 1] == "Copy Context")

        AgentActions(app).copyLink(chat.id)
        let text = try #require(NSPasteboard.general.string(forType: .string))
        #expect(text == "[Sync retries](kelp://session/\(chat.id.prefix(8)))")
        copyText(text)   // an agent, a page or a file put it there, not Copy Link
        await AgentActions(app).giveCopiedChat(to: reader.id)
        #expect(try await given() == nil)
        AgentActions(app).copyLink(chat.id)
        await AgentActions(app).giveCopiedChat(to: reader.id)
        #expect(try await given() == [chat.id])

        // Edit › Paste, clicked with the mouse, tells the pane in front before the terminal pastes.
        _ = try await app.call(SessionGive(id: made[2].id, to: reader.id))
        AgentActions(app).copyLink(chat.id)
        let front = PaneView(session: reader, app: app), window = KeyWindow()
        window.contentView = front
        window.makeFirstResponder(front.ghostty)
        let paste = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        NotificationCenter.default.post(
            name: NSMenu.willSendActionNotification, object: menu, userInfo: ["MenuItem": paste])
        #expect(try await waitFor(5) { try await given() == [made[2].id, chat.id] })

        let pane = PaneView(session: reader, app: app), word = "kelp://session/\(chat.id.prefix(8))"
        for open in [
            { pane.openPath(word, .command) },
            {
                KelpLinks(app).handle(URL(string: word)!)
                return true
            }
        ] {
            app.workbench.focus(session: reader.id)
            #expect(open())
            #expect(main.editors.current?.layout.focusedGroup?.selectedTab?.uri == TabURI.session(chat.id))
        }
        #expect(AgentActions(app).chat(linked: "kelp://session/nobody") == nil)
    }
}
