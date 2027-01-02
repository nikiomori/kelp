import AppKit
import Foundation
import Markdown
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinFiles
@_spi(Window) @testable import KelpKit

/// A design or dashboard may be a cloned repository's: shown in Kelp its own scripts, inline handlers and frames don't run,
/// even behind a comment that once hid Kelp's policy (`<!--<head>-->`), and a meta refresh doesn't take the preview to a site,
/// while Kelp's own script beside the page runs and is the one heard.
@MainActor @Test(.timeLimit(minutes: 1)) func anHTMLPagesOwnScriptsDontRun() async throws {
    let page =
        #"<!--<head>--><!DOCTYPE html><html><head><title>t</title><meta http-equiv="refresh" content="0;url=https://example.com/">"#
        + #"</head><body onload="document.title='onload'"><script>document.title = 'ran'; webkit.messageHandlers.kelpSync?.postMessage('page')"#
        + #"</script><p>x</p><iframe srcdoc='<script>parent.document.body.dataset.frame = "ran"</script>'></iframe></body></html>"#
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    let links = PreviewLinks(app: AppModel(builtins: Builtins.tested)), heard = Heard(), decided = Decided(links)
    web.navigationDelegate = decided
    // Heard in both worlds, so a page script that ran would be heard too.
    for world in [MarkdownTab.world, .page] {
        web.configuration.userContentController.add(heard, contentWorld: world, name: "kelpSync")
    }
    let base = tmp()
    links.load(
        page, baseURL: base,
        scripts: ["document.body.dataset.kelp = 'yes'; webkit.messageHandlers.kelpSync.postMessage('kelp')"],
        world: MarkdownTab.world, in: web)
    func js(_ s: String) async -> String? {
        (try? await web.evaluateJavaScript(s, contentWorld: MarkdownTab.world)) as? String
    }
    #expect(try await waitFor { await js("document.readyState") == "complete" })
    // The refresh is tried, and refused, rather than waited out.
    #expect(try await waitFor(10) { decided.refused.contains(where: { $0.hasPrefix("https://example.com") }) })
    #expect(await js("document.title") == "t")
    #expect(await js("document.body.dataset.kelp") == "yes")
    #expect(web.url?.absoluteString == base.absoluteString)
    #expect(heard.bodies == ["kelp"])
    #expect(await js("String(document.body.dataset.frame)") == "undefined")   // nor do its frames'
}

/// Kelp's own renderers still draw in a page whose scripts are off: mermaid's diagram, beside the page.
@MainActor @Test(.timeLimit(minutes: 1)) func mermaidDrawsBesideAScriptlessPage() async throws {
    let md = "```mermaid\ngraph LR\n  A --> B\n```"
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    let links = PreviewLinks(app: AppModel(builtins: Builtins.tested))
    web.navigationDelegate = links
    let html = MarkdownHTML.page(body: MarkdownHTML.render(md), baseURL: nil, dark: false)
    links.load(
        html, baseURL: nil, scripts: [try #require(MarkdownHTML.mermaid(for: md, dark: false))],
        world: MarkdownTab.world, in: web)
    func js(_ s: String) async -> String? {
        (try? await web.evaluateJavaScript(s, contentWorld: MarkdownTab.world)) as? String
    }
    #expect(try await waitFor(10) { await js("document.querySelector('.mermaid svg') ? 'drawn' : 'no'") == "drawn" })
}

/// A document is set to be read: a narrow column in the middle, headings without a line under them, and dots in the
/// margins only, so none in a narrow pane. Slides and reviews keep their own page.
@MainActor @Test(.timeLimit(minutes: 1), arguments: [(1100.0, 720.0, "72px"), (500, 468, "28px")])
func aDocumentIsSetToBeRead(pane: Double, column: Double, above: String) async throws {
    let body = MarkdownHTML.render("# One\n\nWords\n\n## Two\n", marking: true)
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: pane, height: 400))
    func page(reading: Bool) async throws -> [String] {
        web.loadHTMLString(MarkdownHTML.page(body: body, baseURL: nil, dark: true, reading: reading), baseURL: nil)
        #expect(try await waitFor(10) { !web.isLoading })
        let js = """
            (() => {
              const css = s => getComputedStyle(document.querySelector(s));
              return [css('p').width, css('.markdown-body').paddingTop, css('h2').borderBottomWidth,
                String(css('body').backgroundImage.includes('radial-gradient'))];
            })()
            """
        return try await web.evaluateJavaScript(js) as? [String] ?? []
    }
    #expect(try await page(reading: true) == ["\(Int(column))px", above, "0px", "true"])
    #expect(try await page(reading: false).suffix(2) == ["1px", "false"])
}

/// And KaTeX's formulas, with its fonts from inside its CSS.
@MainActor @Test(.timeLimit(minutes: 1)) func mathDrawsBesideAScriptlessPage() async throws {
    let body = MarkdownHTML.render("Euler: $e^{i\\pi} + 1 = 0$\n\n$$\\int_0^1 x\\,dx$$")
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    let links = PreviewLinks(app: AppModel(builtins: Builtins.tested))
    web.navigationDelegate = links
    links.load(
        MarkdownHTML.page(body: body, baseURL: nil, dark: false), baseURL: nil,
        scripts: [try #require(MarkdownHTML.math(for: body))], world: MarkdownTab.world, in: web)
    func js(_ s: String) async -> String? {
        (try? await web.evaluateJavaScript(s, contentWorld: MarkdownTab.world)) as? String
    }
    #expect(try await waitFor(10) { await js("String(document.querySelectorAll('.katex').length)") == "2" })
    #expect(await js("String(document.querySelectorAll('.katex-display').length)") == "1")
    #expect(try await waitFor(10) { await js("String(document.fonts.check('16px KaTeX_Main'))") == "true" })
}

/// What PreviewLinks decides, as it decides it: what it refused.
@MainActor private final class Decided: NSObject, WKNavigationDelegate {
    let links: PreviewLinks
    var refused: [String] = []
    init(_ links: PreviewLinks) { self.links = links }
    func webView(
        _ w: WKWebView, decidePolicyFor a: WKNavigationAction, preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        links.webView(w, decidePolicyFor: a, preferences: preferences) { [weak self] p, prefs in
            if p == .cancel { self?.refused.append(a.request.url?.absoluteString ?? "") }
            decisionHandler(p, prefs)
        }
    }
}

@MainActor private final class Heard: NSObject, WKScriptMessageHandler {
    var bodies: [String] = []
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        bodies.append(m.body as? String ?? "?")
    }
}
