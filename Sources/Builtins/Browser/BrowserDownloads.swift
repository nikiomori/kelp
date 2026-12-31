import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import WorkbenchKit

/// Handles the files a page hands over instead of showing: a link with `download`, an attachment, a type WebKit can't
/// show. Without this, they were cancelled without a word. Files from the user's pages go to ~/Downloads as Safari's
/// do, with a new name when one is already there, a bounce of the Downloads stack, and a banner that shows the file in
/// Finder. A page an agent drives keeps its files in a Kelp folder in the temporary directory, named in the action's
/// answer and the console. Each file is marked as downloaded from the web (quarantine), so Gatekeeper looks at it
/// before it opens.
extension BrowserTab: WKDownloadDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences)
        async
        -> (WKNavigationActionPolicy, WKWebpagePreferences)
    {
        if awaitsHostNetwork { return (.cancel, preferences) }
        if action.request.url?.absoluteString == Self.errorAddress {
            defer { asked.saysError = false }
            return (asked.saysError ? .allow : .cancel, preferences)
        }
        if let url = action.request.url, leavesSharedSite(url, mainFrame: action.targetFrame?.isMainFrame != false) {
            noteLog("[blocked] \(url.absoluteString): another site than the one the user let the agent use")
            return (.cancel, preferences)
        }
        // Every load of a page comes here, in any frame, a redirect and a popup's address included.
        if requiresHostNetwork, let url = action.request.url, url.scheme?.lowercased() == "file" {
            noteLog("[blocked] \(url.absoluteString): a file on the Mac")
            return (.cancel, preferences)
        }
        // For mailto:, tel: or an app's own scheme, WebKit would show its error page over the page the link was on.
        if let url = action.request.url, !Self.inPage.contains(url.scheme?.lowercased() ?? "") {
            if agentAnswers {
                noteLog("[blocked] \(url.absoluteString): not a web page")
            } else {
                hand(over: url, of: action)
            }
            sayAgain()
            return (.cancel, preferences)
        }
        // From an extension's page to the web. The other way only Kelp and the extension go, not a site (`load`).
        if let url = action.request.url, action.targetFrame?.isMainFrame == true, !Self.isExtensions(url),
            needsNewPage(for: url)
        {
            home?.renew(self, at: url.absoluteString)
            return (.cancel, preferences)
        }
        if home?.takes(action, from: self) == true { return (.cancel, preferences) }
        if action.targetFrame?.isMainFrame == true, action.navigationType == .formResubmitted,
            await !sendsAgain()
        {
            return (.cancel, preferences)
        }
        if action.targetFrame?.isMainFrame == true, action.isUsers {
            asked.refused.remove(Self.appByPage)
            home?.comesToFront(self, for: action)
        }
        if isStill(action) { preferences.allowsContentJavaScript = false }
        if action.shouldPerformDownload { downloadDecided = Date() }
        // WebKit comes back for the address as it is written once its encrypted version gave nothing.
        asked.usersLoad = action.isUsers || asked.usersLoad && action.request.url == asked.asWritten
        if action.targetFrame?.isMainFrame == true { setRules(for: action.request, in: preferences) }
        let sends = action.request.httpMethod == "POST"
        // Limit: a part of the page that is sent on from there counts too; the tab only opens without its Back list.
        if action.targetFrame?.isMainFrame == true { sendsForm = sends } else if sends { asked.sentForm = true }
        return (action.shouldPerformDownload ? .download : .allow, preferences)
    }

    /// Opens a page's link to another app: mail in Mail, the rest once the user says so. A page may also go to one by
    /// itself, as one that starts a call does: while it is in front, once until the user goes on or loads it again.
    func hand(over url: URL, of action: WKNavigationAction) {
        guard !asked.opensApp else { return }
        let byUser = action.isUsers || (web as? BrowserWeb)?.menuJustClosed == true
        if !byUser {
            // An advert's frame may not. WebKit gives none for a load of Kelp's own.
            let from = action.value(forKey: "sourceFrame") as? WKFrameInfo
            guard from?.isMainFrame == true, onScreen, !isShut, asked.refused.insert(Self.appByPage).inserted else {
                return
            }
        }
        asked.opensApp = true
        Task { [weak self, app] in
            await Self.openInApp(url, app, !byUser)
            self?.asked.opensApp = false
        }
    }
    private static let appByPage = "app"
    /// A test's stands in for the Mac's.
    static var openInApp: (URL, AppModel, _ byPage: Bool) async -> Void = {
        await PreviewLinks.openInApp($0, in: $1, from: $2 ? .page : .click)
    }

    /// Whether `url` leaves the site where the agent uses the user's login (`loginSite`, subdomains included). While
    /// the agent drives the page it stays on that site; while the user has it, they go where they like (a Google
    /// sign-in).
    func leavesSharedSite(_ url: URL, mainFrame: Bool) -> Bool {
        guard agentAnswers, !agent, giving.grant == nil, mainFrame, url.scheme != "about",
            let site = loginSite ?? AgentSites.site(of: start)
        else { return false }
        return AgentSites.site(of: url.absoluteString).map { !AgentSites.covers(site, $0) } ?? true
    }

    /// The schemes a page loads itself. Any other scheme is a link out of the page.
    private static let inPage = extensionSchemes.union([
        "http", "https", "about", "file", "data", "blob", "javascript"
    ])

    /// The sites the user allowed to download files since Kelp started.
    static var downloadsAllowed: Set<String> = []

    static func downloadsFolder(_ app: AppModel) -> URL {
        let chosen = app.settings[SettingKeys.downloads]
        return chosen.isEmpty
            ? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            : URL(fileURLWithPath: chosen, isDirectory: true)
    }

    private static func allowDownloads(from host: String?, to folder: URL) async -> Bool {
        await confirm(
            host.map { String(localized: "Allow downloads from \($0)?") }
                ?? String(localized: "Allow downloads from this page?"),
            detail: String(localized: "Its files go to the folder “\(folder.lastPathComponent)”."),
            action: String(localized: "Allow"),
            cancel: String(localized: "Don’t Allow"))
    }

    /// Whether the page's response is a file to keep: a type WebKit can't show, or one sent as an attachment.
    static func downloads(_ navigationResponse: WKNavigationResponse) -> Bool {
        let disposition =
            (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        return !navigationResponse.canShowMIMEType || disposition.lowercased().hasPrefix("attachment")
    }

    func webView(_ webView: WKWebView, navigationAction action: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }
    func webView(
        _ webView: WKWebView, navigationResponse response: WKNavigationResponse, didBecome download: WKDownload
    ) {
        download.delegate = self
    }

    /// What the menu's Download items begin on a link, a picture or a video.
    /// Limit: it isn't public. Without it they do nothing.
    @objc(_webView:contextMenuDidCreateDownload:)
    func webView(_ webView: WKWebView, menuBegan download: WKDownload) {
        asked.usersLoad = true
        download.delegate = self
    }
    /// A site opened with Open Anyway gives its files too.
    func download(_ download: WKDownload, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
    { await webView(web, respondTo: challenge) }

    /// What a PDF's own Save button gives: the file itself, which is there already.
    /// Limit: it isn't public. Without it the button does nothing.
    @objc(_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:)
    func webView(_ webView: WKWebView, saves data: Data, as name: String, type: String, from source: URL?) {
        do {
            let to = try place(for: name)
            try data.write(to: to, options: .withoutOverwriting)
            if !agentAnswers { Downloads.of(app).saved(to, size: data.count, from: source, in: self) }
            arrived(to, from: source, on: web.url, size: Int64(data.count))
        } catch { failed(name, error.localizedDescription) }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename name: String)
        async -> URL?
    {
        downloadDecided = nil
        if let item = asked.again { return goOn(item, download, response) }
        // A page can't fill ~/Downloads unasked: a file the user didn't click for is asked about, once per site.
        let host = response.url?.host ?? web.url?.host
        if !agentAnswers, !asked.usersLoad, host.map(Self.downloadsAllowed.contains) != true {
            guard !isShut, await Self.allowDownloads(from: host, to: Self.downloadsFolder(app)) else {
                closeIfEmpty()
                return nil
            }
            if let host { Self.downloadsAllowed.insert(host) }   // a page of no site is asked about each time
        }
        let to: URL
        do { to = try place(for: name) } catch {
            failed(name, error.localizedDescription)
            return nil
        }
        downloading[ObjectIdentifier(download)] = (to, response.url, web.url)
        if agentAnswers {
            noteDownload("\(name) → \(to.path) (started)")
        } else {
            Downloads.of(app).began(download, to: to, in: self)
            closeIfEmpty()
        }
        return to
    }

    /// Where a file of this name goes, in a folder that is there.
    private func place(for name: String) throws -> URL {
        let dir =
            agentAnswers
            ? FileManager.default.temporaryDirectory.appendingPathComponent("kelp-downloads", isDirectory: true)
            : Self.downloadsFolder(app)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = (name as NSString).lastPathComponent.isEmpty ? "download" : (name as NSString).lastPathComponent
        // A name is taken when it's on disk, or is the path of a download still coming (two "report.pdf" at once).
        let coming = Set(downloading.values.map(\.0))
        return Self.free(safe, in: dir) { coming.contains($0) || FileManager.default.fileExists(atPath: $0.path) }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let (to, source, page) = downloading.removeValue(forKey: ObjectIdentifier(download)) else { return }
        if let item = asked.again, !item.isWhole { return Downloads.of(app).startOver(item, in: self) }
        Downloads.of(app).ended(download)
        arrived(to, from: source, on: page, size: download.progress.completedUnitCount)
    }
    /// Marks a file as one from the web, and says that it is there.
    private func arrived(_ to: URL, from source: URL?, on page: URL?, size: Int64) {
        var props: [String: Any] = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload, kLSQuarantineAgentNameKey as String: "Kelp"
        ]
        if !isPrivate {   // macOS keeps a list of these
            props[kLSQuarantineDataURLKey as String] = source
            props[kLSQuarantineOriginURLKey as String] = page
        }
        var values = URLResourceValues(), file = to
        values.quarantineProperties = props
        do { try file.setResourceValues(values) } catch {
            failed(to.lastPathComponent, error.localizedDescription)
            return
        }
        if agentAnswers {
            noteDownload("\(to.path) (done, \(size) bytes)")
            return
        }
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: to.path)
        Banner.show(
            String(localized: "Downloaded \(to.lastPathComponent)"),
            action: (
                String(localized: "Reveal in Finder"),
                {
                    NSWorkspace.shared.activateFileViewerSelecting([to])
                }
            ))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDecided = nil
        let why = Downloads.of(app).failed(download, error, resume: resumeData)
        let name = downloading.removeValue(forKey: ObjectIdentifier(download))?.to.lastPathComponent
        // One that was refused before it had a name, which the user knows.
        if name == nil, !agentAnswers, (error as NSError).code == NSURLErrorCancelled { return }
        failed(name ?? String(localized: "a file"), why ?? error.localizedDescription)
    }

    private func failed(_ name: String, _ why: String) {
        if agentAnswers {
            noteDownload("\(name) failed: \(why)")
            return
        }
        Banner.show(String(localized: "Couldn’t download \(name): \(why)"), style: .error)
    }

    /// Notes a download the agent's page made, in the page's console and in the answer of the action that started it.
    private func noteDownload(_ line: String) {
        noteLog("[download] " + line)
        if let drive { AgentDrive.add(line, to: &drive.downloads) }
    }

    /// Returns `name` in `dir`, or, when that is taken, the next name as Safari picks it: `report-2.pdf`,
    /// `report-3.pdf`…
    nonisolated static func free(_ name: String, in dir: URL, taken: (URL) -> Bool) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = dir.appendingPathComponent(name), number = 1
        while taken(url) {
            number += 1
            url = dir.appendingPathComponent(ext.isEmpty ? "\(base)-\(number)" : "\(base)-\(number).\(ext)")
        }
        return url
    }
}
