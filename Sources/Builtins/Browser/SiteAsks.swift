// What a site asks of the browser itself: the camera, the microphone and where the user is, a name and password in a
// window of the browser's, and to be opened though its certificate can't be checked.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

extension SiteList {
    /// Who may use the camera, the microphone or the Mac's place, or open windows, without asking again ("camera
    /// meet.example.com").
    static let capture = SiteList(key: StateSet.captureKey)
    /// Who gets a no to those, without a question.
    static let never = SiteList(key: "browser.neverSites")

    /// The name a site is kept by: its host, and for any but the usual https one its scheme and port too, as what one
    /// server on this Mac may do is not for the next.
    static func name(_ scheme: String, _ host: String, _ port: Int) -> String {
        let port = port == 0 || port == ["https": 443, "http": 80][scheme] ? "" : ":\(port)"
        return scheme == "https" && port.isEmpty ? host : "\(scheme)://\(host)\(port)"
    }
}

/// What was asked on a tab's pages and answered.
@MainActor
struct PageAsks {
    /// What the user refused. A site that asks again gets the same answer until they reload it or type an address.
    var refused: Set<String> = []
    /// Whether the user's click or key led to the last load.
    var usersLoad = false
    /// Whether Kelp's button is in the store's page (StorePage.swift).
    var storeShown = false
    /// The extension whose own page the tab was made for.
    var extensionPage: String?
    var watches: [NSKeyValueObservation] = []
    /// The page noted in the history last (PageSteps.swift).
    let steps = PageSteps()
    /// Whether a page this tab was at came of a form that was sent. WebKit's record of the tab holds what was sent.
    var sentForm = false
    /// The load the user or Kelp began, until something came of it (`whereItIs`).
    var going: WKNavigation?
    /// The load of Kelp's own page about the last failure.
    var errorPage: WKNavigation?
    /// Whether that load is on its way: nothing else may go to its address.
    var saysError = false
    /// The page itself, until it's there.
    var unsaid: String?
    /// Waits for a network, to open the page that failed without one (PageCutOff.swift).
    var online: Task<Void, Never>?
    /// Whether the page answers nothing (PageHangs.swift). Once its process is ended for that: where to go, if not to
    /// the same page, or whether that is loaded without the cache.
    var hangs = false
    var next: URL?
    var anew: Bool?
    /// Where the link led that opened the tab as a window of its page, or the address that was gone to last.
    var link: URL?
    /// Whether the page's process quit out of sight: it opens again once it's seen.
    var quit = false
    /// When the page's process quit, within the last minute.
    var crashes: [Date] = []
    /// The address as the user typed it, without a scheme, until its page is there.
    var typed: String?
    /// Tells the page that what it prints is done. It holds the tab until then: the Mac's sheet doesn't.
    var printed: (@MainActor () -> Void)?
    /// Whether the user is asked about a link to another app now: a click can begin many of them.
    var opensApp = false
    /// The address whose encrypted version WebKit tries, until something came of it (SiteRules.swift).
    var asWritten: URL?
    let pointer = PagePointer()
    /// The last window it tried to open without a click.
    var window: URL?
    /// The page's notifications that are up, each with the answer it waits for (SiteNews.swift).
    var news: [String: SiteNews.Answer] = [:]
    /// Whether the page may go, while that is asked (PageLeaving.swift).
    let leaving = PageLeaving()
    /// Whether what the tab was opened for was a file.
    var gaveFile = false
    /// The download that goes on in this tab, which is made for it alone (DownloadsAgain.swift).
    var again: Downloads.Item?
}

// MARK: the camera, the microphone and the Mac's place

extension BrowserTab {
    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        // `origin` is the page's own even when a frame of another site in it asks, as in Safari.
        let wanted: [String], question: String, host = Self.shown(origin.site)
        switch type {
        case .camera: (wanted, question) = (["camera"], String(localized: "“\(host)” wants to use the camera"))
        case .microphone:
            (wanted, question) = (["microphone"], String(localized: "“\(host)” wants to use the microphone"))
        default:
            wanted = ["camera", "microphone"]
            question = String(localized: "“\(host)” wants to use the camera and the microphone")
        }
        return await allows(wanted, origin.site, question)
    }
    /// A site's name for the user, who knows a server on this Mac by its port.
    static func shown(_ site: String) -> String { site.components(separatedBy: "://").last ?? site }
    /// The page's site as the lists have it.
    var listed: String? {
        page.url.flatMap { url in
            url.host.map { SiteList.name(url.scheme?.lowercased() ?? "", $0, url.port ?? 0) }
        }
    }

    @available(macOS 27.0, *)
    func webView(
        _ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo
    ) async -> WKPermissionDecision {
        // `origin` is the frame's here. The page it is in let it ask, so it asks in that page's name, as for a camera.
        guard let site = listed else { return .deny }
        return await allows(["location"], site, String(localized: "“\(Self.shown(site))” wants to know where you are"))
    }

    private func allows(_ wanted: [String], _ site: String, _ question: String) async -> WKPermissionDecision {
        if agent || agentAnswers {
            noteDialog("\(wanted.joined(separator: " and ")) → refused (kelp browser ask hands the page to the user)")
            return .deny
        }
        if isShut { return .deny }
        let entries = wanted.map { "\($0) \(site)" }
        if !isPrivate, entries.contains(where: { SiteList.never.has($0, app) }) { return .deny }
        if !isPrivate, entries.allSatisfy({ SiteList.capture.has($0, app) }) { return .grant }
        guard asked.refused.isDisjoint(with: entries) else { return .deny }
        let detail =
            isPrivate ? "" : String(localized: "Kelp remembers it for this site. The page’s ⋯ menu takes it back.")
        let alert = NSAlert(
            question: question, detail: detail, action: String(localized: "Allow"),
            cancel: String(localized: "Don’t Allow"))
        guard await runSheet(alert, on: web.window) == .alertFirstButtonReturn
        else {
            asked.refused.formUnion(entries)
            return .deny
        }
        if !isPrivate { for entry in entries { SiteList.capture.set(entry, true, app) } }
        return .grant
    }

    /// What a page hears that looks up whether it may use the camera before it asks: many show how to allow it first.
    /// Limit: it isn't public. Without it they hear that the user would be asked, whatever was answered.
    @objc(_webView:queryPermission:forOrigin:completionHandler:)
    func webView(
        _ webView: WKWebView, looksUp name: String, for origin: WKSecurityOrigin,
        answer: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        let entry = "\(name == "geolocation" ? "location" : name) \(origin.site)"
        if agent || agentAnswers || asked.refused.contains(entry) { return answer(.deny) }
        if isPrivate { return answer(.prompt) }
        answer(SiteList.never.has(entry, app) ? .deny : SiteList.capture.has(entry, app) ? .grant : .prompt)
    }

    /// The ⋯ menu's ways to take back what this page's site may use without asking.
    func addCapture(to menu: NSMenu) {
        addAllowed(.capture, String(localized: "Camera and Microphone Allowed Here"), to: menu)
        addAllowed(.location, String(localized: "Location Allowed Here"), to: menu)
    }
    private func addAllowed(_ wish: SiteWish, _ title: String, to menu: NSMenu) {
        guard answer(wish) == .allow else { return }
        menu.add(title) { [weak self] in self?.set(wish, .ask) }.state = .on
    }

    /// Whether the page sees or hears the user now, or would with a click on the bar's red button.
    var captures: Bool { web.cameraCaptureState != .none || web.microphoneCaptureState != .none }

    func followCapture() {
        placeBar.blocked.onClick = { [weak self] in
            guard let self else { return }
            let button = placeBar.blocked
            let below = button.isFlipped ? button.bounds.height + Metrics.menuDrop : -Metrics.menuDrop
            blockedMenu()?.popUp(positioning: nil, at: NSPoint(x: 0, y: below), in: button)
        }
        let show: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated { self?.showCapture() }   // WebKit changes these on the main thread
        }
        placeBar.capture.isHidden = !captures
        asked.watches = [
            web.observe(\.cameraCaptureState) { _, _ in show() },
            web.observe(\.microphoneCaptureState) { _, _ in show() }
        ]
        placeBar.capture.onClick = { [weak self] in
            guard let self else { return }
            let on = web.cameraCaptureState == .active || web.microphoneCaptureState == .active
            if web.cameraCaptureState != .none { web.setCameraCaptureState(on ? .muted : .active) }
            if web.microphoneCaptureState != .none { web.setMicrophoneCaptureState(on ? .muted : .active) }
        }
    }
    private func showCapture() {
        let button = placeBar.capture, sees = web.cameraCaptureState != .none
        let on = web.cameraCaptureState == .active || web.microphoneCaptureState == .active
        button.isHidden = !captures
        button.image = .symbol((sees ? "video" : "mic") + (on ? ".fill" : ".slash.fill"))
        button.contentTintColor = on ? .systemRed : .secondaryLabelColor
        button.toolTip =
            on
            ? String(localized: "This page is using your camera or microphone: click to pause it")
            : String(localized: "Paused: click to let the page see or hear you again")
    }
}

extension WKSecurityOrigin {
    var site: String { SiteList.name(`protocol`, host, port) }
}

extension WKNavigationAction {
    /// Whether the user's click or key led to it. WebKit has no public word for it; without its own it counts as so.
    var isUsers: Bool {
        !responds(to: Selector(("_isUserInitiated"))) || value(forKey: "_isUserInitiated") as? Bool != false
    }
    /// Whether a site sent the user on from the address they asked for. Limit: WebKit's answer isn't public. Without
    /// it, none did.
    var isRedirect: Bool {
        responds(to: Selector(("_isRedirect"))) && value(forKey: "_isRedirect") as? Bool == true
    }
}

// MARK: a login the browser asks for, and certificates

extension BrowserTab {
    /// The certificates the user opened a site with though they can't be checked, by the site, until Kelp quits.
    static var trusted: [String: Data] = [:]
    /// The last certificate each site showed.
    private static var shown: [String: Data] = [:]

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?)
    {
        let space = challenge.protectionSpace
        if let trust = space.serverTrust {
            let site = "\(space.host):\(space.port)"
            let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate]
            guard let own = chain?.first.map({ SecCertificateCopyData($0) as Data }) else {
                return (.performDefaultHandling, nil)
            }
            Self.shown[site] = own
            return Self.trusted[site] == own
                ? (.useCredential, URLCredential(trust: trust)) : (.performDefaultHandling, nil)
        }
        // Only the page's own site asks, on a page in sight: a picture from elsewhere on it can't. Once a page; after a
        // Cancel, Reload asks again.
        let asks = "login \(space.host):\(space.port)"
        guard !agent, !agentAnswers, Self.asksInWords.contains(space.authenticationMethod),
            space.host == webView.url?.host, web.window != nil, asked.refused.insert(asks).inserted,
            let typed = await signIn(to: space, again: challenge.previousFailureCount > 0)
        else { return (.performDefaultHandling, nil) }
        asked.refused.remove(asks)
        return (.useCredential, typed)
    }
    private static let asksInWords = [
        NSURLAuthenticationMethodDefault, NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest,
        NSURLAuthenticationMethodNTLM
    ]

    private func signIn(to space: URLProtectionSpace, again: Bool) async -> URLCredential? {
        if isShut { return nil }
        let name = accessory(NSTextField()), password = accessory(NSSecureTextField())
        name.placeholderString = String(localized: "Username")
        password.placeholderString = String(localized: "Password")
        let fields = NSStackView(views: [name, password])
        fields.orientation = .vertical
        fields.spacing = Metrics.gapWide
        for field in [name, password] {
            field.widthAnchor.constraint(equalToConstant: Metrics.alertAccessory).isActive = true
        }
        let lines = [
            again ? String(localized: "That name and password didn’t work.") : nil,
            space.receivesCredentialSecurely
                ? nil : String(localized: "The password goes there unprotected: others on the network can read it.")
        ].compactMap { $0 }
        let alert = NSAlert(
            question: String(localized: "Sign in to \(space.host)"), detail: lines.joined(separator: "\n"),
            action: String(localized: "Sign In"))
        alert.accessoryView = accessory(fields)
        alert.window.initialFirstResponder = name
        name.nextKeyView = password
        guard await runSheet(alert, on: web.window) == .alertFirstButtonReturn else { return nil }
        return URLCredential(user: name.stringValue, password: password.stringValue, persistence: .forSession)
    }

    /// Opens the page that failed though its site's certificate can't be checked.
    func openAnyway() {
        guard let failed, let host = failed.host else { return }
        let site = "\(host):\(failed.port ?? 443)"
        Self.trusted[site] = Self.shown[site]
        reloadPage()
    }
}
