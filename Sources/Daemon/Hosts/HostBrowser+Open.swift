import Core
import Foundation
import os

/// A page a program on the host opens (`BROWSER`, which is `kelp open` there). A sign-in or any other site opens in the
/// Mac's default browser, where the user's passwords and passkeys are; a page of the host's own (localhost) opens in a
/// Browser tab beside the terminal, its port brought here, as a clicked link in the terminal does.
extension HostBrowser {
    enum Opening: Equatable {
        /// In the default browser, after bringing the host's port a sign-in calls back on (its `redirect_uri`).
        case outside(String, callback: Int?)
        /// The host's own page, in a Browser tab.
        case tab(String)
        /// Not a web page: nothing opens.
        case refused
    }

    static func opening(_ url: String) -> Opening {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
            ["http", "https"].contains(scheme), parts.host?.isEmpty == false
        else { return .refused }
        if BrowserWords.isLoopback(host: parts.host) { return .tab(url) }
        let back = parts.queryItems?.first { ["redirect_uri", "redirect_url"].contains($0.name.lowercased()) }?.value
        let callback = back.flatMap(URLComponents.init(string:)).flatMap {
            BrowserWords.isLoopback(host: $0.host) ? $0.port : nil
        }
        return .outside(url, callback: callback)
    }

    /// Opens `url` from the session's host and returns the exit code `kelp open` gives.
    /// Limit: a sign-in calls back on its port here only when that port is free here; else it lands elsewhere.
    func open(_ session: String, _ url: String, _ say: Say) -> Int32 {
        guard let channel = channel(session) else {
            say.error("This session has ended in Kelp: kelp open works again once it runs there.")
            return 1
        }
        let remote = channel.remote, wid = worktree(session)
        switch Self.opening(url) {
        case .refused:
            Log.session.info("not opening a page from \(remote.host, privacy: .public): it isn't http or https")
            return 1
        case .outside(let page, let callback):
            if let callback, let wid {
                _ = Log.session.attempt("bringing the sign-in's port \(callback) from \(remote.host)") {
                    try forwards.forward("localhost:\(callback)", in: wid, remote)
                }
            }
            return outside.withLock { $0 }(page) ? 0 : 1
        case .tab(let page):
            guard let wid else { return 1 }
            let here = forwards.forward(url: page, in: wid, remote)
            do {
                _ = try call(session, UIOpen(uri: here, split: "right", worktreeId: wid), page: nil)
                return 0
            } catch {
                say.error("kelp open: " + error.rpcMessage)
                return 1
            }
        }
    }

    /// Opens a page in the Mac's default browser.
    @Sendable static func openOutside(_ url: String) -> Bool {
        Log.session.attempt("opening a page in the default browser") {
            try Subprocess.output(["/usr/bin/open", url], cwd: NSHomeDirectory(), timeLimit: 10)
        } != nil
    }
}
