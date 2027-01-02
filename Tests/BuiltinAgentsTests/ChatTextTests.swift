import AppKit
import Core
import SwiftUI
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

extension OneAtATime {
    /// ⌘+, ⌘− and ⌘0 in a chat change the text of all chats, by a point and not without end. Its terminal leaves them
    /// to the terminal's own text.
    @MainActor @Test func theKeysForTheTextsSizeAreTheChatsInAChat() throws {
        let app = BareApp().app
        app.sessions = [Session(id: "s", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        let tab = try #require(SessionTab(uri: TabURI.session("s"), app: app))
        var size: Double { app.settings[SettingKeys.chatFontSize] }
        tab.pane.showChat(true)
        #expect(tab.zoomContent(by: 1) && size == 15)
        #expect(tab.zoomContent(by: -1) && tab.zoomContent(by: -1) && size == 13)
        for _ in 0..<30 { _ = tab.zoomContent(by: 1) }
        #expect(size == 28)
        #expect(tab.zoomContent(by: nil) && size == 14)
        tab.pane.showChat(false)
        #expect(!tab.zoomContent(by: 1) && size == 14)
    }

    /// The messages and the field of a chat that is open grow at once, and are as they were afterwards.
    @MainActor @Test func anOpenChatFollowsTheTextsSize() async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app), handle = ChatField.Handle()
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        let words = Array(repeating: "Eight words that are to fill a line.", count: 40).joined(separator: " ")
        model.show(.init(turns: [.init(id: "a", role: .agent, text: words)], more: false, known: true))
        ChatText.follow(app)
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: handle))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        let page = {
            view.layoutSubtreeIfNeeded()
            return view.allSubviews(of: NSScrollView.self).compactMap(\.documentView?.frame.height).max() ?? 0
        }
        let field = { handle.prompt?.frame.height ?? 0 }
        #expect(try await waitFor { page() > 300 && field() > 0 })
        let (text, line) = (page(), field())
        app.settings.apply([SettingKeys.chatFontSize.key: 21])
        #expect(try await waitFor { page() > text * 1.5 && field() > line * 1.3 })
        app.settings.apply([:])
        #expect(try await waitFor { page() == text && field() == line })
    }
}
