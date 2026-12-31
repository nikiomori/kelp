import AppKit
import DesignKit
import KelpKit
import WebKit
import os

/// How a page looks, small, for a card by a link to it: laid out as wide as a window, at half its size. It is seen as
/// `PageVisit` reads one, by a visitor who is signed in nowhere, and nothing of it is kept. What shows is a picture of
/// it, taken again as more of the page comes, so nothing on it plays or moves.
@MainActor
final class PagePreview: NSView, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    static let scale: CGFloat = 0.5
    private static let handler = "kelpPreview"

    enum State: Equatable { case loading, shown, failed }
    private(set) var state = State.loading {
        didSet {
            guard state != oldValue else { return }
            spinner.isHidden = state != .loading
            if state != .loading { spinner.stopAnimation(nil) }
            failure.isHidden = state != .failed
            picture.isHidden = state != .shown
        }
    }
    let picture = NSImageView()
    private let web: WKWebView
    private let cover = NSView(), spinner = Spinner.small()
    private let failure = NSTextField(labelWithString: String(localized: "The page didn’t open"))
    /// How many pictures were asked for, and which of them shows: one that comes after a later one is dropped.
    private var asked = 0, shows = 0

    init(_ url: URL, size: NSSize, ground: NSColor) {
        let setup = PageVisit.setup()
        let page = NSRect(x: 0, y: 0, width: size.width / Self.scale, height: size.height / Self.scale)
        web = WKWebView(frame: page, configuration: setup)
        super.init(frame: NSRect(origin: .zero, size: size))
        clipsToBounds = true
        // The page is under its picture: one that is in no window puts off its scripts and leaves out its pictures.
        addSubview(web)
        cover.wantsLayer = true
        cover.layer?.backgroundColor = ground.cgColor
        pin(cover)
        picture.imageScaling = .scaleAxesIndependently
        picture.isHidden = true
        // Not by constraints: a picture asks for its own size, twice the card's.
        picture.frame = cover.bounds
        picture.autoresizingMask = [.width, .height]
        cover.addSubview(picture)
        failure.font = .ui(TextSize.body)
        failure.textColor = .secondaryLabelColor
        failure.isHidden = true
        for view in [spinner, failure] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cover.addSubview(view)
            NSLayoutConstraint.activate([
                view.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
                view.centerYAnchor.constraint(equalTo: cover.centerYAnchor)
            ])
        }
        spinner.startAnimation(nil)
        let scripts = setup.userContentController
        scripts.add(WeakHandler(self), contentWorld: .defaultClient, name: Self.handler)
        scripts.addUserScript(
            WKUserScript(
                source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        web.navigationDelegate = self
        web.uiDelegate = self
        web.load(URLRequest(url: url, timeoutInterval: 15))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Clicks and the wheel are for what is under the card.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: The page

    /// More of the page is there.
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        asked += 1
        let mine = asked
        Task {
            do {
                let shot = WKSnapshotConfiguration()
                shot.rect = web.bounds
                let image = try await web.takeSnapshot(configuration: shot)
                guard mine > shows, state != .failed else { return }
                shows = mine
                picture.image = image
                state = .shown
            } catch {
                Logger.kelp("browser").debug("a page's picture for a link: \(error)")   // the next one may come
            }
        }
    }

    private func failed(_ error: Error? = nil) {
        // A page that leads on to another one before it came ends this way too.
        if state == .loading, (error as? URLError)?.code != .cancelled { state = .failed }
    }
    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_: WKWebView, didFail _: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_: WKWebView) { failed() }

    /// A preview opens no other app and saves no file.
    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        return ["http", "https", "about", "blob", "data"].contains(scheme) && !action.shouldPerformDownload
            ? .allow : .cancel
    }
    func webView(_: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .cancel
    }
    func webView(
        _: WKWebView, decideMediaCapturePermissionsFor _: WKSecurityOrigin, initiatedBy _: WKFrameInfo,
        type _: WKMediaCaptureType
    ) async -> WKPermissionDecision { .deny }

    /// Says when more of the page is there, at most three times a second and until three seconds after it loaded. A
    /// page with nothing on it yet says so only at the end.
    private static let script = """
        (() => {
          let timer;
          const bare = () => !document.body?.innerText.trim() && !document.querySelector('img, svg, canvas, video');
          const say = () => { timer = undefined; if (!bare()) webkit.messageHandlers.\(handler).postMessage(0) };
          const soon = () => { timer ??= setTimeout(say, 300) };
          const watch = new MutationObserver(soon);
          watch.observe(document, { childList: true, subtree: true, characterData: true });
          addEventListener('load', () => {
            soon();
            setTimeout(() => {
              watch.disconnect();
              clearTimeout(timer);
              webkit.messageHandlers.\(handler).postMessage(0);
            }, 3000);
          });
        })();
        """
}
