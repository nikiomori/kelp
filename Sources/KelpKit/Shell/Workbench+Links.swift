// A web link clicked in a chat: on a page beside it, or in the Mac's own browser.
import Core
import Foundation
import WorkbenchKit

extension String {
    private static let words = ":~:"
    /// Whether a web address leads to words on its page (`#:~:text=…`), as an agent's answer does to where it read
    /// something. WebKit goes there and lights them up.
    var leadsToWords: Bool { contains(Self.words) }
    /// The page's own address, without the words the link leads to.
    package var withoutWords: String {
        guard let words = range(of: Self.words) else { return self }
        let page = self[..<words.lowerBound]
        return String(page.hasSuffix("#") ? page.dropLast() : page)
    }
}

extension URL {
    package var withoutWords: URL { URL(string: absoluteString.withoutWords) ?? self }
}

@MainActor
extension Workbench {
    /// Whether a chat's web link opens beside the chat: a page is in sight there, the link leads to words on its own,
    /// or the Mac opens its links in Kelp. Any other is for the Mac's browser.
    package func takes(link: String) -> Bool {
        app.extensions.all.place != nil && (inPlace || link.leadsToWords || PreviewLinks.kelpOpensLinks)
    }

    /// Shows a chat's web link beside the chat: on the chat's own page at that address, or else in a tab of the user's.
    package func follow(link: String, of session: String?) {
        guard let place = makePlace() else { return }
        if !inPlace { see(.both) }
        if let session, let workspace = app.session(session)?.worktreeId, hasPageBeside(workspace),
            let page = page(at: link, of: session, in: workspace)
        {
            show(page: page, in: workspace, keys: true)
            place.goTo(words: link)
        } else {
            place.open(fromChat: link)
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
