// A web link clicked in a chat: on a page beside it.
import AppKit
import Core
import WorkbenchKit

extension String {
    /// The page's own address, without the words the link leads to (`#:~:text=…`), as an agent's answer does to where
    /// it read something. WebKit goes there and lights them up.
    package var withoutWords: String {
        guard let words = range(of: ":~:") else { return self }
        let page = self[..<words.lowerBound]
        return String(page.hasSuffix("#") ? page.dropLast() : page)
    }
}

extension URL {
    package var withoutWords: URL { URL(string: absoluteString.withoutWords) ?? self }
}

@MainActor
extension Workbench {
    /// Whether a chat's web links open beside the chat: while a built-in brings pages.
    package var takesLinks: Bool { app.extensions.all.place != nil }

    /// The pages open in the browser, and what one of them says, or any other (`WindowPlace.read`).
    package var pagesToName: [(title: String, address: String)] { place?.named ?? [] }
    package func read(page address: String) async -> PageText? { await makePlace()?.read(address) }
    /// How a page looks, small (`WindowPlace.preview`). nil while no built-in brings pages.
    package func preview(page: URL, size: NSSize, ground: NSColor) -> NSView? {
        makePlace()?.preview(page, size: size, ground: ground)
    }

    /// Shows a chat's web link beside the chat: on the chat's own page at that address, or else in a tab of the user's.
    package func follow(link: String, of session: String?) {
        guard let place = makePlace() else { return }
        let wasAlone = !inPlace
        if !inPlace { see(.both) }
        if let session, let workspace = app.session(session)?.worktreeId, hasPageBeside(workspace),
            let page = page(at: link, of: session, in: workspace)
        {
            show(page: page, in: workspace, keys: true)
            place.goTo(words: link)
            if wasAlone { following.byLink = page.id }
        } else {
            place.open(fromChat: link, of: session, alone: wasAlone)
            showWeb()
        }
    }

    private func page(at link: String, of session: String, in workspace: String) -> TabRef? {
        let chats = ChatTabs(app: app), chat = chats.chat(of: session)
        let driven = ChatTabs.drivers(in: workspace, app)
        return layouts[workspace].allTabs.last {
            isPage($0.uri) && TabURI.pageURL($0.uri) == link.withoutWords
                && chats.belongs($0, to: chat, driven: driven)
        }
    }
}
