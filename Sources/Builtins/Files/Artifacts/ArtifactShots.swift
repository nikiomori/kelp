import AppKit
import Core
import DesignKit
import KelpKit
import Markdown
import WebKit

/// Takes pictures of pages for the Artifacts card, the way Safari shows sites. Each page is laid out off screen at a
/// desktop window's width, with its scripts off and its links going nowhere, and its top is taken at the card's
/// proportions. A live page squeezed into the card was laid out too narrow (boards cut off, columns crushed, a scroll
/// bar). Only one page loads at a time, so a newer request replaces one still loading. Pictures are cached per page
/// and version while the panel lives. A chat's picture (`picture(_:base:width:dark:)`) is the page laid out as wide as
/// it is shown, and whole.
@MainActor
final class ArtifactShots: NSObject, WKNavigationDelegate {
    /// The size a page is laid out at: a desktop window, at the card's proportions.
    static let page = NSSize(width: 1280, height: 802)
    /// When a page hasn't finished loading by then (a font or image never comes), its picture is taken as it is.
    private let wait: TimeInterval
    /// Whether the page taken last had finished loading.
    private(set) var isWhole = true

    private let cache = NSCache<NSString, NSImage>()
    private var loading: (navigation: WKNavigation?, done: CheckedContinuation<Void, Never>)?
    /// How many pictures have been asked for. When a page has loaded, a request that is no longer the latest gives up.
    private var asked = 0
    /// Where the page that loads is, and whether it is one Kelp made around frames (`PageFace.hasFrames`).
    private var place: URL?, hasFrames = false
    init(wait: TimeInterval = 5) { self.wait = wait }
    private lazy var web: WKWebView = {
        let config = WKWebViewConfiguration.pooled()
        config.websiteDataStore = .nonPersistent()   // a picture from the web is asked for without the user's sign-ins
        // Off screen, so no layout sizes it.
        let web = WKWebView(frame: NSRect(origin: .zero, size: Self.page), configuration: config)
        web.navigationDelegate = self
        return web
    }()

    /// Returns the page's picture, as wide as the card. Returns nil when it couldn't be drawn, or when a newer page was
    /// asked for meanwhile.
    func picture(_ face: PageFace, base: URL, key: String, dark: Bool, board: Bool) async -> NSImage? {
        let key = "\(key)|\(dark)" as NSString
        if let kept = cache.object(forKey: key) { return kept }
        do {
            guard try await load(face, base: base, dark: dark) != nil else { return nil }
            let rect = board ? await boardRect() : CGRect(origin: .zero, size: Self.page)
            let image = try await shot(rect, width: ArtifactCard.size.width)
            cache.setObject(image, forKey: key)
            return image
        } catch { return nil }
    }

    /// Returns the page's picture for a chat: laid out `width` wide, and as tall as it is, up to `Metrics.chatPage`.
    func picture(_ face: PageFace, base: URL, width: CGFloat, dark: Bool) async throws -> NSImage? {
        web.setFrameSize(NSSize(width: width, height: Metrics.chatPage))
        guard let tall = try await load(face, base: base, dark: dark), tall > 0 else { return nil }
        return try await shot(CGRect(x: 0, y: 0, width: width, height: min(tall, Metrics.chatPage)), width: width)
    }

    private func shot(_ rect: CGRect, width: CGFloat) async throws -> NSImage {
        let shot = WKSnapshotConfiguration()
        shot.rect = rect
        shot.snapshotWidth = NSNumber(value: Double(width))
        return try await web.takeSnapshot(configuration: shot)
    }

    /// Loads the page, and returns how tall it is once it stands, or nil when a newer page was asked for meanwhile.
    private func load(_ face: PageFace, base: URL, dark: Bool) async throws -> CGFloat? {
        finish()   // a page still loading is given up
        asked += 1
        let mine = asked
        web.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        (place, hasFrames, isWhole) = (base, face.hasFrames, true)
        let scripts = web.configuration.userContentController
        scripts.removeAllUserScripts()
        for source in face.scripts {
            scripts.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
        await withCheckedContinuation { done in
            loading = (web.loadHTMLString(face.html + PageFace.noScrollBar, baseURL: base), done)
            let navigation = loading?.navigation
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                MainActor.assumeIsolated {   // asyncAfter on the main queue
                    guard let self, self.loading?.navigation === navigation else { return }
                    self.isWhole = false
                    self.finish()
                }
            }
        }
        guard mine == asked else { return nil }
        let tall = try await face.settle(in: web, plays: false)
        return mine == asked ? tall : nil
    }

    /// Returns the rect of a Design canvas's board, so the card can fit the whole board. The board is the first element
    /// in `x-dc` that isn't the `helmet` (880 × 150, or 390 × 844 for a phone). Other pages are taken at their top.
    /// The board is measured in Kelp's own script world, so the page's own scripts stay off.
    private func boardRect() async -> CGRect {
        let top = CGRect(origin: .zero, size: Self.page)
        let found: Any?
        do {
            found = try await web.callAsyncJavaScript(
                """
                const e = document.querySelector('x-dc > :not(helmet, script, style)')
                  ?? document.body.firstElementChild
                if (!e) return null
                const r = e.getBoundingClientRect()
                return [r.left, r.top, r.width, r.height]
                """, contentWorld: .defaultClient)
        } catch { return top }
        guard let rect = found as? [Double], rect.count == 4, rect[2] >= 40, rect[3] >= 20 else { return top }
        return CGRect(x: rect[0], y: rect[1], width: min(rect[2], 4000), height: min(rect[3], rect[2] * 2))
    }

    private func finish(_ navigation: WKNavigation? = nil) {
        guard let loading, navigation == nil || navigation === loading.navigation else { return }
        self.loading = nil
        loading.done.resume()
    }

    // The page's own scripts don't run (`PageFace`), and nothing takes it elsewhere: it's never on screen to be
    // clicked, and a refresh written in it isn't followed.
    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        preferences.allowsContentJavaScript = hasFrames
        let stays = action.targetFrame?.isMainFrame == false || action.request.url == place
        decisionHandler(action.navigationType == .other && stays ? .allow : .cancel, preferences)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(navigation) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(navigation)
    }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) { finish(navigation) }
}

extension ArtifactShots {
    /// Draws the picture of a page's file, the way its tab draws it (`PageFace`). The file is read through the daemon,
    /// as a tab reads it. nil when the daemon refuses it (too big), it can't be drawn, or the task is cancelled.
    func picture(file path: String, version: Double, dark: Bool, board: Bool, app: AppModel) async -> NSImage? {
        guard let text = await app.quiet(FilesRead(path: path))?.text, !Task.isCancelled else { return nil }
        let face = await Task.detached { PageFace(text, at: path, dark: dark) }.value
        guard !Task.isCancelled else { return nil }
        let base = URL(fileURLWithPath: path).deletingLastPathComponent()
        return await picture(face, base: base, key: "\(path)|\(version)", dark: dark, board: board)
    }
}
