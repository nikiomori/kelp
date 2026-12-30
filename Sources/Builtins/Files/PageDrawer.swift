import AppKit
import Core
import EditorKit
import KelpKit
import Markdown
import WebKit
import os

/// Draws what a Markdown page shows whole (tables, pictures, diagrams, formulas, HTML) the way the reading page draws
/// it. All of it is laid out in one web page off screen, and the editor gets a picture of each.
@MainActor
final class PageDrawer: NSObject, WKNavigationDelegate {
    /// How long a picture from the web is waited for.
    private static let wait = 4000
    private static let keeps = Duration.seconds(60)
    /// Room for a wide table.
    private static let width: CGFloat = 2400
    private static let world = WKContentWorld.world(name: "kelp")
    /// The web page the last drawing left. The next one takes it, whatever file it's for: a new one starts in 50 ms.
    static var spare: WKWebView?
    /// Lets `spare` go, with its process, once nothing was drawn for a while.
    private static var idle: Task<Void, any Error>?

    /// The text's folder.
    var folder: URL
    private var loading: CheckedContinuation<Void, Never>?
    /// The drawing being made: the next one waits for it.
    private var running: Task<[PageObject: PagePicture], Never>?

    init(folder: URL) { self.folder = folder }

    /// Draws `objects` of the page `editor` shows, in the size and the colours its words have.
    func draw(_ objects: [PageObject], for editor: CodeEditor, dark: Bool) async -> [PageObject: PagePicture] {
        let definitions = editor.definitions, text = editor.pageText
        let before = running
        before?.cancel()
        let task = Task { [weak self] () -> [PageObject: PagePicture] in
            _ = await before?.value
            guard !Task.isCancelled, let self else { return [:] }
            return await make(objects, definitions, text, dark)
        }
        running = task
        return await task.value
    }

    private func webView(reading: Bool) async -> WKWebView {
        if let spare = Self.spare {
            Self.spare = nil
            spare.navigationDelegate = self
            return spare
        }
        // Off screen: nothing else sizes it.
        let made = WKWebView(
            frame: NSRect(x: 0, y: 0, width: Self.width, height: 800), configuration: .pooled())
        made.navigationDelegate = self
        // The first page a web view loads can't read the pictures beside the file; those after it can.
        if reading { await load("", folder: nil, in: made) }
        return made
    }

    private static func keep(_ web: WKWebView) {
        spare = web
        idle?.cancel()
        idle = Task {
            try await Task.sleep(for: keeps)
            spare = nil
        }
    }

    /// `folder`: the one the page may read. WebKit asks the system for that at each load, and the main thread waits for
    /// the answer: 10 to 25 ms while the Mac is busy, and 5 s when none comes.
    private func load(_ html: String, folder: URL?, in web: WKWebView) async {
        await withCheckedContinuation { done in
            loading = done
            web.loadHTMLString(html, baseURL: folder)
        }
    }

    private func make(
        _ objects: [PageObject], _ definitions: String, _ text: CodeEditor.PageText, _ dark: Bool
    ) async -> [PageObject: PagePicture] {
        let folder = folder
        let page = (background: text.background.hexString, text: text.color.hexString)
        let look: MarkdownHTML.ObjectLook = (dark, page, CodeEditor.pageLink.hexString)
        let sources = objects.map { (source: $0.source, width: Double($0.width)) }
        // Off the main thread: a diagram brings mermaid's 5.5 MB script.
        let (html, scripts, reading) = await Task.detached {
            MarkdownHTML.objects(
                sources, definitions: definitions, baseURL: folder, look: look, text: (text.size, text.line))
        }.value
        guard !Task.isCancelled else { return [:] }
        let web = await webView(reading: reading)
        web.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let content = web.configuration.userContentController
        content.removeAllUserScripts()
        for script in scripts {
            content.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        }
        await load(html, folder: reading ? folder : nil, in: web)
        do {
            let found = try await web.callAsyncJavaScript(
                MarkdownHTML.objectBoxes, arguments: ["wait": Self.wait], contentWorld: Self.world)
            let made = try await pictures(of: objects, found as? [[String: Any]] ?? [], in: web)
            // Pictures from the disk stay in its memory: it would show them again after they changed.
            if !reading { Self.keep(web) }
            return made
        } catch {
            // The web page went away: each row takes a line, and a click shows its Markdown.
            Logger.kelp("markdown").error("drawing \(objects.count) of a page's objects: \(error)")
            return [:]
        }
    }

    private func pictures(
        of objects: [PageObject], _ found: [[String: Any]], in web: WKWebView
    ) async throws -> [PageObject: PagePicture] {
        let boxes = found.map { Self.rect($0["box"]) ?? .zero }
        web.frame.size.height = max(1, boxes.map(\.maxY).max() ?? 1)
        var made: [PageObject: PagePicture] = [:]
        for ((object, box), found) in zip(zip(objects, boxes), found) {
            guard !Task.isCancelled else { return [:] }
            guard box.width >= 1, box.height >= 1 else { continue }
            let shot = WKSnapshotConfiguration()
            shot.rect = box.integral
            let image = try await web.takeSnapshot(configuration: shot)
            let links = (found["links"] as? [[String: Any]] ?? []).compactMap { link in
                Self.rect(link["box"]).flatMap { box in (link["address"] as? String).map { (rect: box, address: $0) } }
            }
            made[object] = PagePicture(image: image, size: shot.rect.size, links: links)
        }
        return made
    }

    private static func rect(_ value: Any?) -> NSRect? {
        guard let n = value as? [Double], n.count == 4 else { return nil }
        return NSRect(x: n[0], y: n[1], width: n[2], height: n[3])
    }

    private func finish() {
        loading?.resume()
        loading = nil
    }

    // The document's own scripts don't run, and nothing takes the page elsewhere.
    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        preferences.allowsContentJavaScript = false
        decisionHandler(action.navigationType == .other ? .allow : .cancel, preferences)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish() }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) { finish() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish() }
}
