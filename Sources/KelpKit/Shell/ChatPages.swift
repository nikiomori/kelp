// The pages of the chats in the pages' half: a page an agent opened is a tab beside its chat, and shows there once it's
// chosen. From then on that half goes along with the chats, until the user goes to a tab of their own.
import Core
import WorkbenchKit

/// A tab of a workspace that shows in the pages' half.
@_spi(Window) public struct ChatPage: Equatable { @_spi(Window) public let tab: String, workspace: String }

/// How the pages' half goes along with the chats.
@_spi(Window) public struct PageFollowing {
    /// Whether it does. The user's own tab stands in for a chat that has no page.
    @_spi(Window) public var isOn = false
    /// The chat used last, and where.
    @_spi(Window) public var chat: String?, workspace: String?
    /// The page seen last with each chat.
    var seen: [String: String] = [:]
    /// The page the chat's link brought in sight while the chat had the window: that has it again once the page closes.
    var byLink: String?
}

@MainActor
extension Workbench {
    /// Whether the web pages of a workspace's chats have the pages' half to show in.
    package func hasPageBeside(_ workspace: String) -> Bool { inPlace && !inOwnWindow(workspace) }
    /// The page of a chat's that has the pages' half beside a workspace.
    func pageBeside(_ workspace: String) -> String? {
        hasPageBeside(workspace) && chatPage?.workspace == workspace ? chatPage?.tab : nil
    }
    /// The pages `chat` works in that nothing on screen shows, for the small picture over it. While one of them has the
    /// pages' half there is none, and the row under the chat's tab lists them.
    package func smallPages(of chat: String) -> [TabRef] {
        guard let workspace = app.session(chat)?.worktreeId else { return [] }
        let pages = layouts[workspace].smallPages(of: chat)
        return pages.contains { $0.id == pageBeside(workspace) } ? [] : pages
    }
    func isPage(_ uri: String) -> Bool { app.extensions.tabProvider(for: uri)?.isPage == true }

    /// The chat used last in the workspace on screen, whose helpers count as itself.
    private var chatInUse: String? { agentInFront.map { ChatTabs(app: app).chat(of: $0.id) } }
    private func opener(of tab: TabRef, in workspace: String) -> String? {
        ChatTabs(app: app).openers(tab, driven: ChatTabs.drivers(in: workspace, app)).last
    }

    /// Shows a page of the workspace on screen in the pages' half. The chat that opened it comes in front beside it.
    func show(page tab: TabRef, in workspace: String, keys: Bool) {
        // A paused one isn't woken for its page, which stands beside the chat in use then.
        let opener = opener(of: tab, in: workspace).flatMap { app.session($0)?.status == .paused ? nil : $0 }
        let chat = opener ?? chatInUse,
            comes = opener != nil && (opener != following.chat || workspace != following.workspace)
        (following.isOn, following.chat, following.workspace) = (true, chat, workspace)
        if comes, let row = opener.flatMap({ layouts[workspace].tab(uri: TabURI.session($0)) }) {
            editors?.area(workspace)?.select(row.id, focus: false)
            lastSession = opener   // at once: with only the page in sight no focus moves
        }
        put(tab, in: workspace)
        if keys { showWeb() }
    }

    /// A page was opened to be seen (`kelp open`). An agent's comes in sight only while the half shows the pages of its
    /// chat and the user isn't busy in one of them. Otherwise its tab waits.
    func showOpened(_ uri: String, in workspace: String?) {
        guard let workspace = workspace ?? workspaceId, hasPageBeside(workspace),
            let tab = layouts[workspace].pageTab(for: uri) ?? layouts[workspace].tab(uri: uri), isPage(tab.uri)
        else { return }
        let opener = opener(of: tab, in: workspace)
        if let opener, !following.isOn || webHasKeys || opener != following.chat { return }
        editors?.area(workspace)?.select(tab.id, focus: false)
    }

    /// The pages' half goes along when another chat is used, or another workspace comes on screen.
    func followChat() {
        if inOwnWindow(following.workspace) {   // a group takes its pages along to a window of its own
            following.workspace = nil
            letGoOfPage()
        }
        // A terminal or a file in front leaves the chat that was used the one in use.
        guard !inOwnWindow(workspaceId), lastSession == agentInFront?.id || following.workspace != workspaceId,
            case let chat = chatInUse, chat != following.chat || workspaceId != following.workspace
        else { return }
        (following.chat, following.workspace) = (chat, workspaceId)
        bringPage()
    }

    /// Shows the page of the chat in use: the one seen last with it, or else its newest. The user's own tab stays when
    /// they went to it, and stands in for a chat without a page.
    func bringPage() {
        guard following.isOn else { return }
        guard let workspace = following.workspace, hasPageBeside(workspace) else { return letGoOfPage() }
        put(pageOfChat(in: workspace), in: workspace)
    }
    /// The page of the chat in use that the pages' half shows with it.
    @_spi(Window) public func pageOfChat(in workspace: String) -> TabRef? {
        let layout = layouts[workspace], inPanes = Set(layout.groups.values.compactMap { $0.selectedTab?.id })
        let pages = layout.allTabs.filter { isPage($0.uri) && !inPanes.contains($0.id) }
        let chats = ChatTabs(app: app), driven = ChatTabs.drivers(in: workspace, app)
        return following.chat.flatMap { chat in
            pages.first { $0.id == following.seen[chat] }
                ?? pages.last { chats.belongs($0, to: chat, driven: driven) }
        }
    }

    /// The user goes to one of their own tabs: it stays, whichever chat they use.
    package func choseOwnTab() {
        following.isOn = false
        letGoOfPage()
    }

    /// Takes the chat's page out of the pages' half, for a pane to show it.
    func letGoOfPage() { if chatPage != nil { put(nil, in: "") } }

    /// Closes the tab of the chat's page that shows, as ⌘W does. One that a link brought leaves the chat as it was.
    package func closeChatPage() {
        guard let chatPage else { return }
        let chat = chatPage.tab == following.byLink ? following.chat : nil
        if chat != nil { see(.chats) }
        editors?.area(chatPage.workspace)?.closeTab(chatPage.tab)
        chat.map(focus(session:))
    }

    private func put(_ tab: TabRef?, in workspace: String) {
        let next = tab.map { ChatPage(tab: $0.id, workspace: workspace) }
        guard next != chatPage else { return }
        let content = tab.flatMap { content($0, in: workspace) }
        chatPage = content == nil ? nil : next
        if let chat = following.chat, let chatPage { following.seen[chat] = chatPage.tab }
        place?.show(page: content, of: tab.flatMap { opener(of: $0, in: workspace) })
    }
}
