import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import WorkbenchKit

/// One web page as a tab: address bar, back/forward, and Design Mode (click an element → its HTML, computed
/// styles and a cropped screenshot go into the focused agent's prompt).
@MainActor @Observable
final class BrowserTab: NSObject, SoundingTab, WKNavigationDelegate, WKScriptMessageHandler, NSTextFieldDelegate {
    private static let progressHeight: CGFloat = 2   // the loading line
    let view: NSView
    let web: WKWebView
    let address = AddressField()
    /// The key at the end of the address field (`PasswordKey`).
    @ObservationIgnored private(set) lazy var key = PasswordKey(self)
    let designButton = IconButton(
        .symbol("cursorarrow.rays", String(localized: "Design Mode")), tip: "", target: nil, action: nil)
    /// The workspace's servers, shown instead of a blank page.
    let ports: PortsView
    let app: AppModel
    var designOn = false
    @ObservationIgnored var clicks = DesignClicks()
    @ObservationIgnored var clickWatch: Any?
    /// The mouse held on the page in Design Mode, which may become a drag (BrowserPart.swift).
    @ObservationIgnored var press: PartPress?
    /// Views for the tab of an agent's page that also holds its subagents' pages (BrowserPages.swift). `switchSlot`
    /// holds the row that switches between the pages, over `pageArea`, which holds this page's own content and the
    /// subagents' pages. On a subagent's page, `host` is the tab the page is in.
    let switchSlot = NSView(), pageArea = NSView()
    @ObservationIgnored private(set) lazy var switchHeight = switchSlot.heightAnchor.constraint(equalToConstant: 0)
    @ObservationIgnored private(set) var ownContent = NSView()
    @ObservationIgnored private(set) lazy var pageSet = PageSet(host: self)
    @ObservationIgnored weak var host: BrowserTab?
    /// The browser the page is a tab of (`BrowserPlace`); nil for a tab beside the agents.
    @ObservationIgnored private(set) weak var home: BrowserPlace?
    @ObservationIgnored let placeBar = PlaceBar()
    /// What its address is on over the pages' half; nil in a pane, where the bar is its own (`PageToolbar`).
    @ObservationIgnored weak var plate: PlaceAddress?
    @ObservationIgnored let toolbar = PageToolbar()   // in a pane
    /// The user's clicks and keys in the page while an agent drives it (`watchUser`).
    @ObservationIgnored var userWatch: Any?
    /// The file of a local page (`preview:/path/page.html`), shown as the browser sees it and reloaded whenever a file
    /// next to it changes.
    var previewFile: String? { start.hasPrefix("preview:") ? String(start.dropFirst("preview:".count)) : nil }
    @ObservationIgnored var watcher: FileWatcher?
    @ObservationIgnored lazy var whenShown = WhenShown(view)
    /// The page's address and title as of its last commit or load. What the tab shows follows these.
    var page: (url: URL?, title: String?) = (nil, nil)
    /// Whether the page makes sound, and what the user chose with this tab's speaker (BrowserSound.swift).
    var heard: (playing: Bool, muteChoice: Bool?) = (false, nil)
    @ObservationIgnored var floating: Task<Bool, Never>?
    @ObservationIgnored var soundWatch: SoundWatch?
    /// How the page runs (BrowserReadings.swift).
    var readings = PageReadings()
    @ObservationIgnored let meter = PageMeter()
    /// Whether the tab is on screen, and what keeps its page awake while it isn't (PageSleep.swift).
    var onScreen = false
    @ObservationIgnored var holds = PageHolds()
    /// Whether the page now loading answers a form.
    @ObservationIgnored var sendsForm = false
    private(set) var loading = false
    /// Where the link under the pointer goes.
    @ObservationIgnored private(set) lazy var linkLine = LinkLine()
    /// The page in the user's own language, and its article alone.
    let translation = PageTranslation(), reader = PageReader()
    /// The page as it was, while Open Again gives it a new process.
    @ObservationIgnored var reopening: Any?
    @ObservationIgnored private(set) lazy var growth = PageLine(
        "exclamationmark.triangle", String(localized: "This page keeps growing"),
        button: String(localized: "Open Again"),
        tip: String(localized: "Loads the page again and returns its memory")
    ) { [weak self] in self?.openAgain() }
    @ObservationIgnored private(set) lazy var stuck = PageLine(button: String(localized: "Open Again")) { [weak self] in
        self?.reloadPage()
    }
    /// What the page is tested under (BrowserConditions.swift), the line that says it, and what slows its process.
    var conditions = PageConditions()
    @ObservationIgnored private(set) lazy var changed = PageLine(
        "slider.horizontal.3", button: String(localized: "Reset"), tip: String(localized: "The page as it comes again")
    ) { [weak self] in self?.test(under: PageConditions()) }
    @ObservationIgnored var brake: ProcessBrake?
    var uri: String {
        let shown = previewFile != nil ? start : page.url?.absoluteString ?? start
        guard agent else { return shown }
        return TabURI.agentPage(shown.isEmpty && pageSet.ownOpened ? "about:blank" : shown, session: ownerSession)
    }
    let start: String
    let ownerSession: String?
    /// Whether this is an agent's page (`kelp browser open`), whose own cookies and storage go when the tab closes.
    let agent: Bool
    let openedByPage: Bool
    /// The site where an agent drives this page with the user's login (`AgentSites`), or nil; and the site's entry
    /// that the strip's Stop took away, which its Undo puts back.
    var loginSite: String?
    @ObservationIgnored var loginStopped: JSONValue?
    @ObservationIgnored var followsLogins = false
    /// Why the last load failed, until the next one commits (`kelp browser` says it).
    var loadError: String?
    /// The address that failed, while its error page shows; the bar, the tab and Reload keep to it, not to about:blank.
    var failed: URL?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    /// ⌘F on the page, made the first time it is needed.
    @ObservationIgnored lazy var finding = WebFind(web: web, world: Self.world, over: view) { [weak self] in
        self?.focus()
    }
    /// The workspace's servers, watched while a local address failed, so the page loads again once its port is served.
    @ObservationIgnored lazy var serving = Watched(.ports, in: app)
    /// How far the page has loaded, as a line under the bar while it loads, its fill read when its layer updates.
    @ObservationIgnored private let progress = FillStack()
    @ObservationIgnored private lazy var progressWidth = progress.widthAnchor.constraint(equalToConstant: 0)
    /// What the address bar had after its last change, as typed and as Kelp completed it.
    @ObservationIgnored var typedLast: [String] = []
    let back = IconButton(.symbol("chevron.left"), tip: String(localized: "Back"), target: nil, action: nil)
    let forward = IconButton(
        .symbol("chevron.right"), tip: String(localized: "Forward"), target: nil, action: nil)
    private let reload = IconButton(
        .symbol("arrow.clockwise"), tip: String(localized: "Reload (⌘R)"), target: nil, action: nil)
    /// This page's id among the pages agents drive (`AgentPages`).
    let pageId = UUID().uuidString
    /// What `kelp browser` keeps on this tab once an agent drives the page (`watch()`). It is nil on a page only the
    /// user browses.
    @ObservationIgnored var drive: AgentDrive?
    /// Once a password has been sent to this web view, no agent may inspect it (even through Back or a restored
    /// shared-tab reference), unless the user gives it the page: then it waits for the sign-in (`waitForSignIn`). The
    /// user's cookies can still be shared in a fresh tab.
    @ObservationIgnored var usedSavedPassword = false
    /// The frame Kelp filled last, when the fields weren't the page's own.
    @ObservationIgnored var filledFrame: WKFrameInfo?
    /// The login fields the user clicks in the page, and what they sign in with (PageLogins.swift).
    @ObservationIgnored private(set) lazy var logins = PageLogins(self)
    @ObservationIgnored let errors = PageErrors()
    /// What the user selects on the page, to write to a chat about (PageWords.swift).
    @ObservationIgnored let words = PageWords()
    @ObservationIgnored let pageWatch = PageWatch()
    @ObservationIgnored let pull = PagePull()
    @ObservationIgnored var awake: Task<Void, Never>?   // `stayAwake`
    /// Over the page while Kelp signs the agent in and shuts it out (AgentLogins.swift). Nothing loads here meanwhile.
    @ObservationIgnored var signInCover: NSView?
    /// The downloads under way (BrowserDownloads.swift), with each download's destination, source and page.
    @ObservationIgnored var downloading: [ObjectIdentifier: (to: URL, source: URL?, page: URL?)] = [:]
    /// When WebKit last decided a navigation is a download with no destination yet. An action's answer waits for the
    /// download (5 s at most, in case it never starts), since on a busy Mac it can begin after the answer's first look.
    @ObservationIgnored var downloadDecided: Date?
    var downloadComing: Bool { downloadDecided.map { Date().timeIntervalSince($0) < 5 } ?? false }
    /// The bar under the toolbar once an agent drives the page (BrowserHold.swift). It says in two lines who has the
    /// page, and what the agent does there, with Take Over or Hand Back. It has no height until then.
    @ObservationIgnored let agentSlot = NSView()
    @ObservationIgnored private(set) lazy var agentSlotHeight = agentSlot.heightAnchor.constraint(equalToConstant: 0)
    @ObservationIgnored let agentLabel = NSTextField(labelWithString: "")
    @ObservationIgnored let agentStep = LitLabel(labelWithString: "")
    @ObservationIgnored let agentDetail = NSTextField(labelWithString: "")
    @ObservationIgnored let agentIcon = NSImageView()
    @ObservationIgnored let agentButton = PointerButton()
    @ObservationIgnored var followsSteps = false
    /// The chat the user gave this page to (BrowserGive.swift).
    @ObservationIgnored let giving = PageGiving()
    /// The recording of the page in progress (BrowserRecording.swift), and the file the last recording went to.
    @ObservationIgnored var recording: PageRecording?
    @ObservationIgnored var lastRecording: URL?
    /// The bar's button that shows the page is being recorded (by the user or an agent) and stops the recording.
    let recordButton = IconButton(
        .symbol("record.circle"), tip: String(localized: "Stop Recording"), target: nil, action: nil)
    /// The host before the address, on a page an agent there drives (BrowserHostPage.swift).
    @ObservationIgnored let hostChip = PointerButton(title: "") {}
    @ObservationIgnored var asked = PageAsks()
    @ObservationIgnored var webFill: [NSLayoutConstraint] = []
    @ObservationIgnored var webFixed: [NSLayoutConstraint] = []
    /// The window that holds the page while an agent works in it out of view, the agent's actions under way, and
    /// what lets the page rest once the agent stops (BrowserAwake.swift).
    @ObservationIgnored var park: PagePark?
    @ObservationIgnored var acting = 0
    @ObservationIgnored let resting = Debounce()
    /// The page this tab shows now: its own, or a subagent's (`pageSet`).
    var shownPage: BrowserTab { agent ? pageSet.shownTab : self }

    /// `workspace` is the one whose editor area holds the tab: a page there keeps the logins of its project's profile.
    /// For a tab of the browser's own (`home`) it is the space.
    /// `asleep` is what a page kept while it slept.
    init(
        uri: String, app: AppModel, workspace: String? = nil, asleep: SleepingPage? = nil, home: BrowserPlace? = nil
    ) {
        self.home = home
        agent = TabURI.scheme(uri) == TabURI.agentScheme
        ownerSession = TabURI.agentPageSession(uri)
        start = TabURI.pageURL(uri)
        self.app = app
        ports = PortsView(app: app)
        let store =
            agent
            ? .nonPersistent()
            : asleep?.store ?? home?.store(in: workspace) ?? Self.store(app.profile(ofWorkspace: workspace))
        let cfg = Self.setup(for: start, home: store.isPersistent ? home : nil)
        if !Self.isExtensions(URL(string: start)) { cfg.websiteDataStore = store }
        cfg.preferences.isElementFullscreenEnabled = true
        cfg.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")   // off in an app's own pages
        cfg.applicationNameForUserAgent = Self.safariName
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")   // "Inspect Element" in the page's context menu
        // A window the user's page opened (BrowserDialogs.swift) is WebKit's, with the opener's cookies, and loads.
        let opened = agent ? nil : BrowserTab.opened.removeValue(forKey: start)
        openedByPage = opened != nil
        web = opened?.web ?? BrowserWeb(frame: .zero, configuration: cfg)
        web.allowsBackForwardNavigationGestures = true
        let browser = Self.defaultBrowser()
        let ext = IconButton(browser?.icon ?? .symbol("safari"), tip: Self.openIn(browser), target: nil, action: nil)
        let more = IconButton(
            .symbol("ellipsis.circle"), tip: String(localized: "More Actions"), target: nil, action: nil)
        address.placeholderString = String(localized: "Search or enter address")
        address.font = .ui(TextSize.body)
        address.lineBreakMode = .byTruncatingTail
        designButton.isOn = false
        designButton.toolTip = String(
            localized:
                "Design Mode: click an element to send its source, HTML, CSS and a screenshot to the agent, or drag it onto a chat (⌥-click copies them, ⇧-click copies its picture for an artifact’s mark)"
        )
        designButton.setAccessibilityLabel(String(localized: "Design Mode"))   // the tip is its help, not its name
        recordButton.contentTintColor = .systemRed
        recordButton.isHidden = true
        let tools = [placeBar.capture, recordButton, giving.button, meter.slow, meter.button, designButton, ext, more]
        let bar: NSView =
            home == nil
            ? toolbar.make(
                .init(leading: [back, forward, reload, hostChip], address: address, tools: tools, paneOnly: [ext]))
            : placeBar.bar(
                [back, forward, reload], address, inPlate: [translation.button],
                [errors.pill, recordButton, reader.button, more],
                sight: app.workbench.sightButton(over: .web))
        let body = NSView(), stage = PageStage(for: web, in: body)
        body.pin(ports)
        progress.fill = .themeAccent
        progress.alphaValue = 0
        progress.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(progress)
        let box = BrowserBox()
        view = box
        super.init()
        let under = stacked(agentSlot, changed, growth, stuck, body)
        ownContent = home == nil ? stacked(bar, under) : placeBar.stack(bar, over: under, on: app.workbench.placeCard())
        pageArea.pin(ownContent)
        box.pin(stacked(switchSlot, pageArea))
        for height in [agentSlotHeight, switchHeight] { height.isActive = true }
        webFill = [
            web.topAnchor.constraint(equalTo: stage.topAnchor),
            web.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: stage.trailingAnchor)
        ]
        // A page wider than the pane starts at the pane's left edge and is cut on the right. A page taller than the
        // pane is cut at the bottom.
        let middle = web.centerXAnchor.constraint(equalTo: stage.centerXAnchor)
        middle.priority = .defaultLow
        webFixed = [
            web.topAnchor.constraint(equalTo: stage.topAnchor),
            web.leadingAnchor.constraint(greaterThanOrEqualTo: stage.leadingAnchor), middle
        ]
        NSLayoutConstraint.activate(webFill)
        NSLayoutConstraint.activate([
            progress.topAnchor.constraint(equalTo: body.topAnchor),
            progress.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            progress.heightAnchor.constraint(equalToConstant: Self.progressHeight), progressWidth
        ])
        ports.onOpen = { [weak self] u in self?.load(u) }
        (web.navigationDelegate, web.uiDelegate) = (self, self)
        web.configuration.userContentController.add(WeakHandler(self), name: "kelp")
        aimButtons()
        follow()
        followPage(box)
        ext.target = self
        ext.action = #selector(openExternal)
        more.target = self
        more.action = #selector(showMore(_:))
        showHostChip()
        address.hold(key.button)
        if agent { watch() }
        track(owner: self) { [weak self] in
            self?.failedServed ?? false
        } changed: { [weak self] served in
            if served { self?.reloadPage() }
        }
        if let asleep {
            wake(asleep)
        } else if let opened {
            take(opened)
        } else if !agent || ownerSession != nil || previewFile != nil || !Self.loopback(start) {
            // An agent's page from before owners were recorded loads as it did, but for a local address: which
            // machine's localhost it was (this Mac's or an ssh host's) isn't known.
            load(start)
        }
    }

    /// What the tab listens to on its page, set before the page loads.
    private func followPage(_ box: BrowserBox) {
        followMenus()
        followIcon()
        if let home {
            placeBar.seal.isHidden = !isPrivate
            placeBar.add.onClick = { [weak home] in home?.ask() }
            placeBar.add.toolTip = app.extensions.hint(
                String(localized: "Ask an agent, or put a page or a note beside this one"), "browser.ask")
            placeBar.close.onClick = { [weak self, weak home] in self.map { home?.closeHalf($0) } }
            followLinks()
            reader.follow(self)
            translation.follow(self)
            words.follow(self)
            pageWatch.follow(self)
            errors.follow(self)
            if #available(macOS 15.4, *) {
                followStores()
                followExtensions(box)
            }
        }
        box.reload = { [weak self] in self?.shownPage.reloadPage() }
        box.find = { [weak self] in self?.shownPage.finding.perform($0) }
        box.zoom = { [weak self] in self?.shownPage.zoom($0) }
        box.isHeard = { [weak self] in self?.isHeard == true }
        box.freed = { [weak self] in self?.shownPage.gavePointerBack == true }
        box.stop = { [weak self] in self?.shownPage.stopsLoading() == true }
        followSound()
        followNews()
        followLook()
        followCapture()
        followHistory()
        followReadings()
        followGiving()
        followSleep(box)
        logins.follow()
    }

    private func aimButtons() {
        address.delegate = self
        address.target = self
        address.action = #selector(go)
        back.target = self
        back.action = #selector(goBack)
        forward.target = web
        forward.action = #selector(WKWebView.goForward(_:))
        reload.target = self
        reload.action = #selector(reloadOrStop)
        designButton.target = self
        designButton.action = #selector(toggleDesign)
        recordButton.target = self
        recordButton.action = #selector(saveRecording)
    }

    isolated deinit {
        park?.end()
        AgentPages.of(app).closed(pageId)
        stopWatchingUser()
    }

    /// Makes the bar follow the page as WebKit changes it (KVO, delivered on the main thread). Back and Forward are
    /// enabled only when there's a page that way, and Reload turns into Stop while loading. A single-page app's own
    /// changes of address and title (pushState, document.title) reach the bar and the tab, not just loads.
    private func follow() {
        watches = [
            web.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.showButtons() } },
            web.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.showButtons() } },
            web.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.showButtons() } },
            web.observe(\.estimatedProgress) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.showProgress() }
            },
            web.observe(\.url) { [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.showPage()
                    self?.stepped()
                    self?.key.read()
                }
            },
            web.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.showPage() } }
        ]
        showButtons()
    }

    func showButtons() {
        followStart()
        back.isEnabled = (canGoBack || home?.opener(of: self) != nil || leadsToAgent) && signInCover == nil
        forward.isEnabled = web.canGoForward && signInCover == nil
        reload.image = .symbol(web.isLoading ? "xmark" : "arrow.clockwise")
        reload.toolTip = web.isLoading ? String(localized: "Stop Loading") : String(localized: "Reload (⌘R)")
        if loading != web.isLoading { loading = web.isLoading }
        showProgress()
    }

    /// The line grows as the page loads and fades once it has.
    private func showProgress() {
        let width = progress.superview?.bounds.width ?? 0, loading = web.isLoading
        progress.needsDisplay = true   // reads the accent again, which light/dark or a theme may have changed
        if loading, progress.alphaValue == 0 { progressWidth.constant = 0 }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(loading ? Motion.fast : Motion.disappear)
            progressWidth.animator().constant = width * (loading ? web.estimatedProgress : 1)
            progress.animator().alphaValue = loading && web.estimatedProgress < 1 ? 1 : 0
        }
    }

    @objc private func reloadOrStop() {
        if web.isLoading, !asked.hangs { web.stopLoading() } else { reloadPage() }
    }
}
