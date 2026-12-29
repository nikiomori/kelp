// Hidden web pages go to sleep: the page's process ends and its memory goes back, and the tab opens as it was when it
// shows again (`SleepingTab`).
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

extension SettingKeys {
    /// Minutes a hidden page stays awake, and the gigabytes past which a page's line says it keeps growing. 0 is never.
    static let sleepPages = Setting<Double>("browser.sleepMinutes", 5)
    static let bigPage = Setting<Double>("browser.bigPageGB", 1)
    /// Whether the video being watched floats as the user leaves its tab (`floatWatched`).
    static let floatVideo = Setting<Bool>("browser.floatVideo", true)
}

/// The user's pages nobody looks at, and when each goes to sleep. The last two hidden stay awake, so going back and
/// forth between pages loads nothing. When the Mac runs short of memory, every page that may sleep does at once.
@MainActor
final class PageSleep {
    static func of(_ app: AppModel) -> PageSleep { app.part { PageSleep(app) } }
    static let kept = 2

    private struct Hidden {
        weak var page: BrowserTab?
        var since: Date
    }
    private let app: AppModel
    /// The page hidden longest is first.
    private var hidden: [Hidden] = []
    private let next = Debounce()
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    private init(_ app: AppModel) {
        self.app = app
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.sleepAll() }   // the source's queue is main
        }
        pressure.activate()
        track(owner: self, now: false) {
            app.settings[SettingKeys.sleepPages]
        } changed: { [weak self] _ in
            self?.check()
        }
    }

    /// A page came on screen, or left it, or was opened behind the others.
    func moved(_ page: BrowserTab, shown: Bool, now: Date = Date()) {
        hidden.removeAll { $0.page == nil || $0.page === page }
        if !shown { hidden.append(Hidden(page: page, since: now)) }
        check(now: now)
    }

    /// Puts to sleep the pages whose time has come, and waits for the next one's. A page that can't sleep yet (it
    /// plays, it holds typed text) is asked again after as long.
    func check(now: Date = Date()) {
        next.cancel()
        hidden.removeAll { $0.page == nil }
        let wait = app.settings[SettingKeys.sleepPages] * 60
        guard wait > 0, hidden.count > Self.kept else { return }
        for index in hidden.dropLast(Self.kept).indices where now.timeIntervalSince(hidden[index].since) >= wait {
            hidden[index].page?.sleep()
            hidden[index].since = now
        }
        guard let first = hidden.dropLast(Self.kept).map(\.since).min() else { return }
        next.after(first.timeIntervalSince(now) + wait) { [weak self] in self?.check() }
    }

    func sleepAll() { hidden.forEach { $0.page?.sleep() } }
}

/// What would be lost with the page (`BrowserTab.staysAwake`), as its document says.
struct PageHolds {
    /// The frames the user typed in.
    var typed: [WKFrameInfo] = []
    /// The page was opened by another one and can still speak to it (a sign-in's window).
    var opener = false
    /// The page answers a form that was sent. Opening it again would send the form again.
    var posted = false
}

/// What a tab keeps of its page while it sleeps.
struct SleepingPage {
    let page: (url: URL?, title: String?), state: Any?, store: WKWebsiteDataStore
    let muteChoice: Bool?, conditions: PageConditions, usedSavedPassword: Bool
    var sentForm = false
}

extension BrowserTab: SleepingTab {
    private var busy: Bool {
        awaited || giving.grant != nil || heard.playing || !downloading.isEmpty || downloadComing
            || recording != nil || designOn || reader.on || floatsVideo
            || web.isLoading || web.cameraCaptureState != .none || web.microphoneCaptureState != .none
            || logins.holds || holds.opener || holds.posted || failed != nil || page.url == nil
    }
    /// Whether the page is waited for though nobody sees it: by an agent, or for its news.
    var awaited: Bool { agent || drive != nil || tellsNews || pageWatch.state == .watching }
    var staysAwake: Bool { busy || !holds.typed.isEmpty }

    /// Lets go of the page if nothing is lost with it, once its frames said whether the text typed in them is still
    /// there (a sent message isn't), and the page itself that it may go (a file on its way to the site may not).
    /// Limit: a sign-in's window loses the page that opened it, if that one sleeps before the sign-in is done.
    func sleep() {
        guard !busy else { return }
        Task {
            for frame in holds.typed where await holdsText(in: frame) { return }
            guard await losesNothing(), !busy, !onScreen else { return }
            letGo()
        }
    }

    private func letGo() {
        keepState()
        if let home { home.sleep(self) } else { app.workbench.sleep(self) }
    }

    func holdsText(in frame: WKFrameInfo) async -> Bool {
        await withCheckedContinuation { said in
            web.evaluateJavaScript("__kelpHolds()", in: frame, in: Self.world) {
                guard case .success(let holds) = $0 else { return said.resume(returning: false) }   // the frame is gone
                said.resume(returning: holds as? Bool != false)
            }
        }
    }

    func waking() -> @MainActor () -> TabContent {
        let kept = SleepingPage(
            page: page, state: web.interactionState, store: web.configuration.websiteDataStore,
            muteChoice: heard.muteChoice, conditions: conditions,
            usedSavedPassword: usedSavedPassword, sentForm: asked.sentForm)
        return { [uri, app, weak home] in BrowserTab(uri: uri, app: app, asleep: kept, home: home) }
    }

    /// Opens the page as it was before it slept: its address, its history and its scroll.
    func wake(_ kept: SleepingPage) {
        test(under: kept.conditions)   // before its document, which would have to open again
        page = kept.page
        heard.muteChoice = kept.muteChoice
        usedSavedPassword = kept.usedSavedPassword
        asked.sentForm = kept.sentForm
        hideUndrawn()
        web.interactionState = kept.state
        if web.backForwardList.currentItem == nil, let url = kept.page.url {   // WebKit couldn't read it
            web.load(URLRequest(url: url))
        }
        if let previewFile { watchPreview(previewFile) }
        address.stringValue = previewFile ?? kept.page.url?.absoluteString ?? ""
    }

    /// Follows whether the page is on screen: hidden, it waits to sleep; shown, it is weighed.
    func followSleep(_ box: BrowserBox) {
        web.configuration.userContentController.addUserScript(
            WKUserScript(
                source: Self.holdsJS, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        box.moved = { [weak self] in
            guard let self else { return }
            onScreen = view.window != nil
            if onScreen { pageWatch.seen() }
            if onScreen, asked.quit {
                hideUndrawn()
                comeBack()
            }
            backInView()
            slowDown()
            if !onScreen {
                logins.closeList()
                keepState()
                wentSmall()
            }
            if !agent { PageSleep.of(app).moved(self, shown: onScreen) }
            if onScreen { weighAgain() }
        }
    }

    /// Notes what the page said it holds. Returns whether the message was one of these.
    func noteHolds(_ said: [String: Double], in frame: WKFrameInfo) -> Bool {
        if said["typed"] != nil { holds.typed.append(frame) }
        if said["opener"] != nil { holds.opener = true }
        return said["typed"] != nil || said["opener"] != nil
    }

    // MARK: weight

    /// What the page weighs while it is on screen, in steps, so its row doesn't change all the time.
    var weight: String? {
        guard onScreen, let memory = readings.memory, page.url != nil else { return nil }
        let step = memory < 1_073_741_824 ? 10 * 1_048_576 : 1_073_741_824 / 10
        return bytes((memory + step / 2) / step * step)
    }

    /// The page's weight once it is past the limit in Settings, beside an agent: a page being built may leak. In the
    /// browser a site is as large as it is (YouTube has over 1 GB). The page stays open however heavy it gets.
    var tooBig: String? {
        let limit = app.settings[SettingKeys.bigPage] * 1_073_741_824
        return home == nil && limit > 0 && Double(readings.memory ?? 0) > limit ? weight : nil
    }

    /// Opens the page again in a process of its own, as it was. A plain reload keeps the process, which doesn't give
    /// its memory back.
    func openAgain() {
        guard let pid = webProcess else { return reloadPage() }
        reopening = web.interactionState
        kill(pid, SIGKILL)   // `webViewWebContentProcessDidTerminate` brings the page back
    }

    static let holdsJS = """
        (() => { if (window.__kelpHolds) return;
        const post = d => window.webkit.messageHandlers.\(PageMeter.handler).postMessage(d), typed = new Set();
        const full = e => e.isConnected && (e.isContentEditable ? e.textContent : e.value || '').trim() !== '';
        window.__kelpHolds = () => [...typed].some(full);
        const picks = /^(checkbox|radio|range|color|select)/;   // a choice, not text
        addEventListener('input', e => {
          const el = e.composedPath()[0];
          if (!e.isTrusted || !el.isContentEditable && (!('value' in el) || picks.test(el.type))) return;
          typed.forEach(old => old.isConnected || typed.delete(old));   // a field the page took away isn't kept
          if (!told) { told = true; post({typed: 1}); }
          typed.add(el);
        }, true);
        let told = false;
        const opener = () => { if (window === top && window.opener) post({opener: 1}); };
        opener();
        // Back to a page WebKit kept as it was: this script doesn't start again there.
        addEventListener('pageshow', e => { if (e.persisted) { opener(); if (told) post({typed: 1}); } });
        })();
        """
}
