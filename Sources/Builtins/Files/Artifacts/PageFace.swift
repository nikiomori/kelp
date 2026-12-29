import Core
import Foundation
import Markdown
import WebKit

/// An artifact page as it looks outside its own tab: on a card, and in its agent's chat. What the tab adds for work on
/// a page (marks, hand edits, answers, a timeline) stays there.
struct PageFace: Sendable {
    let html: String
    /// Kelp's own scripts, which run beside the page. The page's own never do.
    private(set) var scripts: [String] = []
    /// A page Kelp made around frames (`CanvasPage`), which WebKit draws only while the page may run scripts. What is
    /// in the frames still may not.
    var hasFrames = false

    /// The page kept in the file at `path`, or nil when there is no such file on this Mac, or it is too big.
    /// Call it off the main thread: a canvas reads its boards and the project's design system too.
    static func read(_ path: String, dark: Bool) -> PageFace? {
        Artifacts.small(path, limit: 4 << 20).map {
            PageFace(String(decoding: $0, as: UTF8.self), at: path, dark: dark)
        }
    }

    init(html: String) { self.html = html }

    init(_ text: String, at path: String, dark: Bool) {
        let file = URL(fileURLWithPath: path), folder = file.deletingLastPathComponent()
        let root = MarkdownTab.projectRoot(of: folder.path)
        switch file.lastPathComponent {
        case Artifacts.Kind.design.file:
            let isDashboard = Artifacts.record(in: folder)?.type == Artifacts.Kind.dashboard.rawValue
            let view = CanvasPage.View(themes: dark ? .dark : .light, dashboard: isDashboard)
            let canvas = CanvasSnapshot.live(json: text, folder: folder)
            html = CanvasPage.build(canvas, folder: folder, root: root, view: view).html + Self.canvas
            scripts = [Self.fit]
            hasFrames = true
        case Artifacts.Kind.motion.file:
            html = MotionPage.build(text, folder: folder, root: root).html + Self.canvas
            scripts = [Self.fit, MotionPage.source(fps: 60)]
            hasFrames = true
        case Artifacts.Kind.slides.file:
            let tokens = Artifacts.small(DesignSystem.dir(root: root).appendingPathComponent("tokens.json").path)
            html =
                MarkdownHTML.page(body: MarkdownHTML.render(text, marking: true), baseURL: folder, dark: dark)
                + SlidesPage.style + SlidesPage.tokens(tokens.map { String(decoding: $0, as: UTF8.self) } ?? "")
                + "<style>.kelp-thumbs,.kelp-notes{display:none!important}</style>"
            scripts = [SlidesPage.script(labels: ["of": String(localized: "of"), "notes": "", "slide": ""])]
        case Artifacts.Kind.review.file:
            html =
                MarkdownHTML.page(body: ReviewPage.body(Review(text), sendTo: nil), baseURL: folder, dark: dark)
                + ReviewPage.style + "<style>.k-bar,.k-keys,.k-addnote{display:none!important}</style>"
        case let name where name.hasSuffix(".md"):
            let body = MarkdownHTML.render(text)
            html =
                MarkdownHTML.page(body: body, baseURL: folder, dark: dark, reading: true)
                + "<style>html{min-height:100vh}body{min-height:0}</style>"   // as tall as its words
            scripts = [MarkdownHTML.mermaid(for: text, dark: dark), MarkdownHTML.math(for: body)].compactMap(\.self)
        default:
            html = text
        }
        // They tell the page's tab what happens on it. Here nobody listens, so there is no `webkit` for them.
        if !scripts.isEmpty { scripts.insert("window.webkit ??= { messageHandlers: {} };", at: 0) }
    }

    /// A canvas fills the page: a design with a margin, a dashboard and a motion page to its edges. A dashboard's views
    /// are one under another, as the switch between them is its tab's.
    private static let canvas = """
        <style>body{padding:20px!important}body.kelp-dash,body.kelp-motion-page{padding:0!important}
        .kelp-dash .boards{flex-direction:column}</style>
        """
    /// Takes off the bar of a Mac that always shows scroll bars: it makes a page narrower, and is in its picture.
    static let noScrollBar = "<style>html::-webkit-scrollbar{display:none}</style>"
    /// Makes each board as tall as what is in it, and the canvas as wide as the page.
    private static let fit = """
        window.kelpFit = () => {
          const canvas = document.getElementById('kelp-canvas'), body = document.body; if (!canvas) return;
          for (const f of canvas.querySelectorAll('iframe[data-board]')) {
            const inside = f.contentDocument?.body;
            if (inside && !+f.dataset.h) f.style.height = Math.ceil(inside.getBoundingClientRect().height) + 'px';
          }
          const room = body.clientWidth - 2 * parseFloat(getComputedStyle(body).paddingLeft);
          const z = Math.min(1, room / canvas.scrollWidth);
          canvas.style.setProperty('--z', z);   // the names of the boards stay readable
          canvas.style.transform = 'scale(' + z + ')';
          canvas.style.marginLeft = Math.max(0, (room - canvas.scrollWidth * z) / 2) + 'px';
          body.style.height = Math.ceil(canvas.scrollHeight * z) + 'px';
        };
        addEventListener('resize', kelpFit);
        """

    /// Puts the boards of the page loaded in `web` in place, waits for its diagrams, and returns how tall the page is.
    /// A page that moves is played over and over with `plays`, else held in its middle: at its start there is often
    /// nothing to see yet.
    @MainActor func settle(in web: WKWebView, plays: Bool) async throws -> CGFloat {
        let tall = try await web.callAsyncJavaScript(
            """
            window.kelpFit?.();
            const late = () => [...document.querySelectorAll('.mermaid')].some(d => !d.querySelector('svg'));
            for (let i = 0; i < 60 && late(); i++) await new Promise(r => setTimeout(r, 50));
            const film = window.kelpMotion;
            if (film && plays) { film.setLoop(true); film.seek(0); film.toggle(); }
            else if (film) film.seek(film.middle());
            return Math.ceil(document.body.getBoundingClientRect().height);
            """, arguments: ["plays": plays], contentWorld: .defaultClient)
        return (tall as? Double).map { CGFloat($0) } ?? 0
    }
}
