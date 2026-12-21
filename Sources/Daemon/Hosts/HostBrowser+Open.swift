import Core
import Foundation
import os

/// A page a program on the host opens (`BROWSER`, which is `kelp open` there). A sign-in or any other site opens in the
/// Mac's default browser, where the user's passwords and passkeys are; a page of the host's own (localhost) opens in a
/// Browser tab beside the terminal, its port brought here, as a clicked link in the terminal does. A file of the
/// project there (`kelp open report.pdf`) opens in a tab, as a ⌘-click on its path does. Mail and another app's link
/// go to the app, as `kelp open` on the Mac sends them: mail opens in Mail, and another app's link asks first.
extension HostBrowser {
    enum Opening: Equatable {
        /// In the default browser, after bringing the host's port a sign-in calls back on (its `redirect_uri`).
        case outside(String, callback: Int?)
        /// The host's own page, in a Browser tab.
        case tab(String)
        /// Mail (mailto:) or a link to another app (linear://…), which the app opens as it does from `kelp open` here.
        case app(String)
        /// Nothing Kelp opens: nothing opens, and `kelp open` says why.
        case refused
    }

    static func opening(_ url: String) -> Opening {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased() else { return .refused }
        // Kelp's own addresses, spelled as another app's link: one runs a command, one shows a file of this Mac.
        guard !["terminal", "agent", "agentweb", "preview"].contains(scheme) else { return .refused }
        if scheme == "mailto" || !["http", "https", "file", "kelp"].contains(scheme) && url.contains("://") {
            return .app(url)
        }
        guard ["http", "https"].contains(scheme), parts.host?.isEmpty == false else { return .refused }
        if BrowserWords.isLoopback(host: parts.host) { return .tab(url) }
        let back = parts.queryItems?.first { ["redirect_uri", "redirect_url"].contains($0.name.lowercased()) }?.value
        let callback = back.flatMap(URLComponents.init(string:)).flatMap {
            BrowserWords.isLoopback(host: $0.host) ? $0.port : nil
        }
        return .outside(url, callback: callback)
    }

    /// Opens each of `words` (`kelp open report.pdf ../notes.md`), and returns 0 when all of them opened, else 1.
    func open(_ session: String, _ words: [String], cwd: String, _ say: Say) -> Int32 {
        words.isEmpty ? open(session, "", cwd: cwd, say) : words.map { open(session, $0, cwd: cwd, say) }.max() ?? 0
    }

    /// Opens `url` from the session's host, run in its folder `cwd` there, and returns the exit code `kelp open` gives.
    /// Limit: a sign-in calls back on its port here only when that port is free here; else it lands elsewhere.
    func open(_ session: String, _ url: String, cwd: String, _ say: Say) -> Int32 {
        guard let channel = channel(session) else {
            say.error("This session has ended in Kelp: kelp open works again once it runs there.")
            return 1
        }
        let remote = channel.remote, wid = worktree(session)
        if let file = Self.file(url, cwd: cwd) { return open(session, file, remote, say) }
        switch Self.opening(url) {
        case .refused:
            say.error(
                url.isEmpty
                    ? "kelp open <path|url>…"
                    : "kelp open: Kelp opens web pages, files, mail and links to other apps, not “\(url)”.")
            return 1
        case .app(let link):
            do {
                _ = try call(session, UIOpen(uri: link, worktreeId: wid), page: nil)
                return 0
            } catch {
                say.error("kelp open: " + error.rpcMessage)
                return 1
            }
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

    /// The file a program on the host names to `kelp open`, as a full path there: a path from the folder it runs in
    /// (`cwd`), a full path, or a file:// link, with `:12` for a line, as `kelp open` takes them on the Mac
    /// (`IDE.uri`). Nil for a link of any other kind.
    static func file(_ target: String, cwd: String) -> (path: String, line: Int?)? {
        var path = target, line: Int?
        if let match = target.wholeMatch(of: /(.+):(\d+)/) { (path, line) = (String(match.1), Int(match.2)) }
        if path.lowercased().hasPrefix("file://") {
            guard let named = URL(string: path)?.path, !named.isEmpty else { return nil }
            path = named
        } else if path.isEmpty || path.wholeMatch(of: /[A-Za-z][A-Za-z0-9+.-]*:.*/) != nil {
            return nil
        }
        return (URL(fileURLWithPath: path.hasPrefix("/") ? path : cwd + "/" + path).standardized.path, line)
    }

    /// Opens a file on the host in a tab here, as a ⌘-click on its path does. A file of the session's project opens by
    /// its path in the project's folder here: the tab reads it from the host, and a picture, a PDF or a page is copied
    /// here to show (`files.fetch`). A file elsewhere on the host is copied here first, and its tab shows the copy.
    /// Limit: a folder reached through a link on the host (its `pwd` differs from the project's path) isn't known as
    /// the project's, so its files open as copies.
    private func open(_ session: String, _ file: (path: String, line: Int?), _ remote: RemoteHost, _ say: Say) -> Int32
    {
        guard let rec = store.look("session \(session)", { try $0.session(session) }) ?? nil, let wid = rec.worktreeId
        else {
            say.error("kelp open: This session has ended in Kelp: kelp open works again once it runs there.")
            return 1
        }
        do {
            let here =
                try Paths.relative(file.path, to: remote.path).map { rec.cwd + "/" + $0 }
                ?? FileService(remotes: remotes).fetch(remote, file.path)
            let uri = file.line.map { URL(fileURLWithPath: here).absoluteString + "#L\($0)" } ?? here
            _ = try call(session, UIOpen(uri: uri, worktreeId: wid), page: nil)
            return 0
        } catch {
            say.error("kelp open: \(file.path): " + error.rpcMessage)
            return 1
        }
    }

    /// Opens a page in the Mac's default browser.
    @Sendable static func openOutside(_ url: String) -> Bool {
        Log.session.attempt("opening a page in the default browser") {
            try Subprocess.output(["/usr/bin/open", url], cwd: NSHomeDirectory(), timeLimit: 10)
        } != nil
    }
}
