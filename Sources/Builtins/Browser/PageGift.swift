// A tab of the user's given to a chat: what its page says goes in the chat's message, for the user to write what about.
import AppKit
import Core
import DesignKit
import KelpKit

/// A tab dragged from the list onto a chat. The agent gets the page's address and its text, never the page itself (that
/// is `BrowserGive.swift`).
final class PageGift: ChatGift {
    private let place: BrowserPlace, id: String
    init(_ place: BrowserPlace, _ id: String) { (self.place, self.id) = (place, id) }

    /// A chat that asks something doesn't take it: the words would be typed into its question.
    func goes(to session: String) -> Bool {
        AskChoices.open(place.app).contains { $0.id == session && $0.status != .waiting }
    }
    func give(to session: String) { Task { await place.give(id, to: session) } }
}

extension BrowserPlace {
    /// Whether a tab has a page to give: an empty one doesn't.
    func canGive(_ id: String) -> Bool { tabs[id].map { !$0.address.hasPrefix(PlaceTabs.blank) } == true }

    /// Types the page in the chat's message without sending it, and brings the chat in front beside the page.
    /// Limit: a tab that sleeps gives its address alone, and so does any to a chat on a server, where the file isn't.
    func give(_ id: String, to chat: String) async {
        guard let page = tabs[id], let session = app.session(chat) else { return }
        let here = AgentCatalog.host(app.worktree(session.worktreeId)) == nil
        let address = BrowserTab.shared(URL(string: page.address))
        let file = here ? await live[id]?.savedText(from: address) : nil
        guard await app.call(SessionSend(id: chat, text: Self.gift(address, file: file), enter: false)) != nil else {
            return
        }
        if app.workbench.inPlace { app.workbench.see(.both) }
        app.workbench.focus(session: chat)
    }

    /// Names the page by its address: its title is the site's, and could slip words for the agent into the message.
    nonisolated static func gift(_ address: String, file: String?) -> String {
        "About the page \(address)" + (file.map { " (its text is in \($0))" } ?? "") + ": "
    }

    /// Give to: the chats, those talked to last first, and the projects.
    func addGive(to menu: NSMenu, _ id: String) {
        let chats = AskChoices.open(app).filter { $0.status != .waiting }.prefix(12)
        let list = NSMenu()
        for chat in chats {
            list.add(app.catalog.displayName(chat)) { [weak self] in Task { await self?.give(id, to: chat.id) } }
                .show(app.catalog.icon(chat.agent))
        }
        if !chats.isEmpty, !projectsToGive.isEmpty { list.addItem(.separator()) }
        addProjects(to: list, id)
        menu.add(String(localized: "Give to"), submenu: list).isEnabled = list.numberOfItems > 0 && canGive(id)
    }
}

extension BrowserTab {
    /// Keeps what the page says in a file for an agent on this Mac, which it tells whose words they are. Returns its
    /// path, or nil for a page without words.
    func savedText(from address: String) async -> String? {
        await wordsToKeep(from: address).flatMap { Self.keep($0) }
    }
    func wordsToKeep(from address: String) async -> String? {
        let text = await said().text
        return text.contains { !$0.isWhitespace } ? Self.saved(text, from: address) : nil
    }
    nonisolated static func saved(_ text: String, from address: String) -> String {
        "The text of \(address), as I have it open.\n\(sitesWords)\n\n" + text
    }
}
