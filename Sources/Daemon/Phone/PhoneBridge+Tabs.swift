import Core
import CorePhone
import Foundation

// The browser's tabs on a phone. Kelp's window keeps them in kelpd, so they show with the window closed. A link the
// phone sends needs the window.

extension PhoneBridge {
    /// Turned off, the browser opens no link, and its tabs aren't to be seen on the Mac either.
    private var hasBrowser: Bool { settings[SettingKeys.disabledExtensions]?.contains("kelp.browser") != true }

    /// What the browser keeps, or nil while it was never opened or is off: the phone has no way to its tabs then.
    var keptTabs: JSONValue? {
        guard hasBrowser else { return nil }
        let key = StateKeys.browserSpaces
        return Log.store.attempt("the browser's tabs") { try store.uiState(prefix: key)[key] } ?? nil
    }

    /// GET tabs: the spaces that may leave the Mac, each with its tabs.
    func tabs() -> Reply {
        guard let kept = keptTabs else { return Reply(status: 200, body: .object(["spaces": .array([])])) }
        let read = Log.session.attempt("reading the tabs for a phone") { try JSONValue.from(PhoneTabs(kept)) }
        return read.map { Reply(status: 200, body: $0) } ?? .failed(500, "Couldn't read the tabs.")
    }

    /// POST tabs {url}: opens a web page in the browser on the Mac, behind the tab in front.
    func openTab(_ sent: JSONValue?) -> Reply {
        guard let url = sent?["url"]?.string.flatMap(PhoneTabs.web) else {
            return .failed(400, "This is not a web address.")
        }
        guard url.absoluteString.utf8.count <= PhoneTabs.longest else {
            return .failed(400, "This address is too long.")
        }
        guard hasBrowser else { return .failed(503, "Kelp's Browser is turned off in Settings › Extensions.") }
        guard let clients, !clients.apps.isEmpty else { return .failed(503, "Open Kelp on your Mac first.") }
        clients.notify(PhoneLinkEvent(url: url.absoluteString), to: clients.apps)
        return Reply(status: 204)
    }
}
