import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// A window that counts as the one in front, without being shown.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

extension OneAtATime {
    /// A file's name alone opens it, at its line, when no other file in the project has that name. A file made since is
    /// found once the chat went on. An agent that works in a copy of the project means the file there.
    @Test func aNameAloneOpensTheOnlyFileThatHasIt() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        func make(_ file: String, in folder: String) throws {
            let url = URL(fileURLWithPath: folder + "/" + file)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "a\n".write(to: url, atomically: true, encoding: .utf8)
        }
        for file in ["Sources/Queue.swift", "one/index.ts", "two/index.ts"] { try make(file, in: rig.repo) }
        var session = Session(id: "a", worktreeId: rig.workspace.id, cwd: rig.repo, command: "claude", agent: "claude")
        rig.app.sessions = [session]
        let model = ChatModel(id: "a", app: rig.app)
        func opens() async -> [String: String] {
            await model.files(ChatMarkdown.blocks("`Queue.swift:3` `index.ts` `Gone.swift` `Made.swift`")).mapValues {
                $0.path + "#" + ($0.fragment ?? "")
            }
        }
        #expect(await opens() == ["Queue.swift:3": rig.repo + "/Sources/Queue.swift#L3"])
        try make("Tests/Made.swift", in: rig.repo)
        model.show(.init(turns: [.init(id: "q", role: .user, text: "Go")], more: false, known: true))
        #expect(await opens().keys.sorted() == ["Made.swift", "Queue.swift:3"])
        let copy = rig.root.path + "/copy"
        try make("Sources/Queue.swift", in: copy)
        session.workDir = copy
        rig.app.sessions = [session]
        #expect(await opens()["Queue.swift:3"] == copy + "/Sources/Queue.swift#L3")
    }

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
