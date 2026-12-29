// What the network lets down: a page that came in part stays, and one that didn't come opens once the Mac is online.
import Foundation
import KelpKit
import Network
import WebKit

extension BrowserTab {
    /// The load ended after its page had begun to come. What is there to read, or was typed in it, isn't taken away
    /// for an error.
    func cameInPart(_ error: NSError) {
        // WebKit plays a film or a song at an address of its own, and says 204 as it takes it over from the page.
        if error.domain == "WebKitErrorDomain", error.code == 204 { return finished() }
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return showError(error) }
        let isThere = """
            !!document.body && (/\\S/.test(document.body.innerText)
                || !!document.body.querySelector('img, video, canvas, svg'))
            """
        web.evaluateJavaScript(isThere, in: nil, in: Self.world) { [weak self] said in
            guard let self, !web.isLoading else { return }   // it went elsewhere meanwhile
            guard case .success(let isThere as Bool) = said, isThere else { return showError(error) }
            finished()
            if drive != nil {
                noteLog("[page] it came only in part: \(error.localizedDescription)")
            } else if onScreen {
                Banner.show(error.localizedDescription, style: .error)
            }
        }
    }

    /// Opens the page that failed once the Mac is on a network again. One that failed on a network waits for the user.
    func openOnceOnline() {
        let at = failed
        asked.online?.cancel()
        asked.online = Task { [weak self] in
            var wasOff = false
            for await isOn in Self.network() {
                guard isOn else {
                    wasOff = true
                    continue
                }
                guard wasOff, let self, let at, failed == at else { return }
                return reloadPage()
            }
        }
    }
    /// Whether the Mac is on a network, now and at each change. A test's stands in for it.
    static var network: () -> AsyncStream<Bool> = {
        AsyncStream { said in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { said.yield($0.status == .satisfied) }
            said.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: .main)
        }
    }
}
