import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit

@testable import BuiltinFiles
@testable import Daemon
@testable import KelpKit

/// Pages from claude.ai in a tab: which open there, what the bar says at each step, and the page editor's own bar once
/// Kelp has dressed it.
@MainActor @Suite struct ClaudePagesTests {
    nonisolated static func item(
        _ type: String = "page", url: String? = "https://claude.ai/artifact/a", copy: ArtifactCopy? = .full,
        needsSite: Bool? = nil
    ) -> ArtifactItem {
        var item = ArtifactItem(
            slug: "a", type: type, title: "Plan", created: 1_795_946_400, url: url, target: url ?? "/p/doc.md")
        item.preview = copy == nil ? nil : "/p/.kelp/artifacts/a b/page.html"
        item.copy = copy
        item.needsSite = needsSite
        return item
    }

    @Test(arguments: [
        (item(), true), (item("design"), true), (item(copy: .partial), true),
        (item(copy: nil), false),   // nothing to show here
        (item(needsSite: true), false),   // its data is on claude.ai
        (item("doc", url: "https://claude.ai/docs/a"), false), (item(url: nil), false)
    ])
    func aPageWithAWholeCopyOpensInKelp(item: ArtifactItem, opens: Bool) {
        #expect(ClaudePages.opens(item) == opens)
    }

    @Test func aPagesTabIsNamedByItsFolder() throws {
        let uri = try #require(ClaudePages.uri(Self.item()))
        #expect(uri == "claudepage:/p/.kelp/artifacts/a%20b")
        #expect(ClaudePages.folder(uri) == "/p/.kelp/artifacts/a b")
    }

    /// Kelp first and the browser second; a page that opens in the browser keeps its old menu, and the tab's own menu
    /// doesn't offer to open it.
    @Test(arguments: [
        (item(), false, ["Open", "Open in Browser", "Quick Look", "Copy Link"]),
        (item(), true, ["Open in Browser", "Copy Link"]),
        (item(needsSite: true), false, ["Open in Browser", "Open Copy on This Mac", "Quick Look", "Copy Link"])
    ])
    func theMenuSaysWhereItOpens(item: ArtifactItem, inTab: Bool, titles: [String]) {
        let menu = NSMenu()
        ArtifactActions.addItems(to: menu, BareApp().app, item, open: { _ in }, quickLook: {}, inTab: inTab)
        #expect(menu.items.filter { !$0.isSeparatorItem }.map(\.title) == titles)
    }

    @Test(
        arguments: [
            (.missing(bytes: 38_715_408), false, "Comment · 39 MB"),
            (.missing(bytes: 66_274_048), true, "Comment and Edit · 66 MB"), (.here, false, nil), (.unknown, false, nil)
        ] as [(ClaudePageFacts.Editor, Bool, String?)])
    func theButtonSaysWhatItGetsAndItsWeight(editor: ClaudePageFacts.Editor, canvas: Bool, title: String?) {
        var facts = ClaudePageFacts()
        (facts.editor, facts.canvas) = (editor, canvas)
        #expect(facts.getTitle == title)
    }

    /// What waits on a canvas goes by one button, whose dots say that Kelp asks first.
    @Test(
        arguments: [
            (0, 0, nil), (2, 0, "Send 2 Comments…"), (0, 2, "Send 2 Changes…"), (3, 1, "Send All…")
        ] as [(Int, Int, String?)])
    func theButtonSaysWhatWaits(comments: Int, changes: Int, title: String?) {
        var facts = ClaudePageFacts()
        facts.count(
            .init(
                comments: Array(repeating: .init(id: "a", words: "b"), count: comments),
                changes: Array(repeating: .init(file: "a", words: "b"), count: changes)))
        #expect(facts.sendTitle == title)
    }

    /// The buttons on show in the bar, left to right.
    private func shown(_ bar: ClaudePageBar) -> [String] {
        bar.view.stack.arrangedSubviews.filter { !$0.isHidden }.compactMap { part in
            (part as? TextButton).map { $0.isGlyph ? "logo" : $0.title } ?? (part as? NSTextField)?.stringValue
                ?? (part is DownloadRing ? "ring" : nil)
        }.filter { !$0.isEmpty }
    }

    @Test func theBarSaysHowTheDownloadGoes() {
        let bar = ClaudePageBar()
        var facts = ClaudePageFacts(kind: "Page", place: "On claude.ai", agent: "Codex", hasChat: true)
        facts.editor = .missing(bytes: 39_000_000)
        bar.show(facts, icon: nil)
        #expect(shown(bar) == ["Page", "On claude.ai", "Comment · 39 MB", "Codex"])
        facts.editor = .coming(done: 12_400_000, total: 39_000_000)
        bar.show(facts, icon: nil)
        #expect(shown(bar) == ["Page", "On claude.ai", "ring", "12 of 39 MB", "Codex"])
        facts.editor = .failed("offline")
        facts.hasChat = false
        bar.show(facts, icon: nil)
        #expect(shown(bar) == ["Page", "On claude.ai", "Couldn’t download", "Try Again"])
    }

    /// In a narrow pane words show whole or not at all, and how the download goes always shows.
    @Test(arguments: [
        (
            ClaudePageFacts.Editor.missing(bytes: 39_000_000), 520.0,
            ["Page", "On claude.ai · Nov 29", "Comment · 39 MB", "Claude Code"]
        ),
        (.missing(bytes: 39_000_000), 400, ["Page", "On claude.ai · Nov 29", "Comment · 39 MB", "logo"]),
        (.coming(done: 12_400_000, total: 39_000_000), 300, ["Page", "ring", "12 of 39 MB", "logo"]),
        (.failed("offline"), 340, ["Page", "Couldn’t download", "Try Again", "logo"]),
        (.failed("offline"), 280, ["Couldn’t download", "Try Again", "logo"])
    ])
    func theBarFitsItsPane(editor: ClaudePageFacts.Editor, width: Double, words: [String]) {
        let bar = ClaudePageBar()
        var facts = ClaudePageFacts(kind: "Page", place: "On claude.ai · Nov 29", agent: "Claude Code", hasChat: true)
        facts.editor = editor
        bar.show(facts, icon: NSImage(size: NSSize(width: Metrics.markMenu, height: Metrics.markMenu)))
        bar.width = width
        #expect(shown(bar) == words)
        #expect(bar.view.fittingSize.width <= width)
        bar.width = 900
        #expect(shown(bar).last == "Claude Code" && shown(bar).prefix(2) == ["Page", "On claude.ai · Nov 29"])
    }

    /// The page says its agent works on a comment until the chat's turn ends, also when it starts a while later.
    @Test(
        arguments: [
            ([AgentStatus.done, .working, .waiting, .working, .done], 4), ([.working, .idle], 1), ([.idle, .idle], nil),
            ([.idle, .exited], 1), ([.working, .error], 1)
        ] as [([AgentStatus], Int?)])
    func aCommentIsWorkedOnUntilTheTurnEnds(statuses: [AgentStatus], end: Int?) {
        var turn = CommentTurn(chat: "c")
        #expect(statuses.firstIndex { turn.ends(at: $0) } == end)
    }

    /// Under the comment goes what the agent said last, if it said anything after it.
    @Test func theAnswerIsWhatTheTurnEndedWith() {
        typealias Told = SessionConversation
        func words(_ turns: [Told.Turn]) -> String? {
            CommentTurn.lastWords(.init(turns: turns, more: false, known: true))
        }
        let answer = Told.Turn(id: "2", role: .agent, text: "It is **blue** in `a.css` now.\n\n- one\n- two\n")
        #expect(words([.init(id: "1", role: .user, text: "Make it blue"), answer]) == "It is **blue** in `a.css` now.")
        #expect(words([answer, .init(id: "3", role: .user, text: "And bigger")]) == nil)
        #expect(words([]) == nil)
    }

    /// Under a new comment the editor's "Send to" box starts ticked, and stays as the user leaves it. Nothing the editor
    /// shows blinks.
    @Test func aCommentIsForTheChatUnlessTheUserUnticksIt() async throws {
        let setup = WKWebViewConfiguration.pooled(), heard = Heard(), world = WKContentWorld.world(name: "kelp")
        setup.userContentController.add(heard, contentWorld: world, name: ClaudePageScript.handler)
        setup.userContentController.addUserScript(
            WKUserScript(
                source: ClaudePageScript.frames, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: setup)
        // The editor's markup, in a shadow root: a new comment's box, and the field that changes an old comment.
        let field = "<textarea></textarea><button data-cds=Checkbox data-unchecked>Send to</button>"
        web.loadHTMLString(
            """
            <style>@keyframes pulse { 50% { opacity: .5 } } .animate-pulse { animation: pulse 2s infinite }</style>
            <span class=animate-pulse></span><div id=layer></div><script>
            const layer = document.querySelector('#layer').attachShadow({ mode: 'open' });
            layer.innerHTML = '<div id=new data-cds=CommentComposer>\(field)</div><div id=old>\(field)</div>';
            for (const b of layer.querySelectorAll('button')) b.onclick = () => {
              b.toggleAttribute('data-checked'); b.toggleAttribute('data-unchecked'); };
            </script>
            """, baseURL: nil)
        try await waitFor { heard.said == ["frame"] }
        func after(_ script: String) async throws -> [Bool]? {
            try await web.callAsyncJavaScript(
                """
                const layer = document.querySelector('#layer').shadowRoot, box = layer.querySelector('#new button');
                const write = id => layer.querySelector(id + ' textarea')
                  .dispatchEvent(new InputEvent('input', { bubbles: true, composed: true }));
                \(script)
                return [...layer.querySelectorAll('button')].map(b => b.hasAttribute('data-checked'));
                """, arguments: [:], in: nil, contentWorld: .page) as? [Bool]
        }
        #expect(try await after("write('#new'); write('#old')") == [true, false])
        #expect(try await after("box.click(); write('#new')") == [false, false])
        let blinks = try await web.callAsyncJavaScript(
            "return getComputedStyle(document.querySelector('.animate-pulse')).animationName", arguments: [:], in: nil,
            contentWorld: .page)
        #expect(blinks as? String == "none")
    }

    /// A comment on a canvas waits in Kelp, so the editor's word that it was sent doesn't show there. Its other notices
    /// do, and an ordinary page's comment is sent.
    @Test(arguments: [("design", ["Couldn't save"]), ("page", ["Sent to Codex", "Couldn't save"])])
    func aCanvasDoesntSayThatACommentWasSent(type: String, shown: [String]) async throws {
        let setup = WKWebViewConfiguration.pooled(), heard = Heard(), world = WKContentWorld.world(name: "kelp")
        setup.userContentController.add(heard, contentWorld: world, name: ClaudePageScript.handler)
        setup.userContentController.addUserScript(
            WKUserScript(
                source: ClaudePageScript.frames, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: setup)
        web.loadHTMLString("<div id=notes></div>", baseURL: URL(string: "http://\(type).type.localhost/"))
        try await waitFor { heard.said == ["frame"] }
        let seen = try await web.callAsyncJavaScript(
            """
            for (const words of ['Sent to Codex', "Couldn't save"]) document.querySelector('#notes').insertAdjacentHTML(
              'beforeend', `<div data-toast style="display:flex"><i></i><div data-toast-body><p>${words}</p></div></div>`);
            await new Promise(done => setTimeout(done));
            return [...document.querySelectorAll('[data-toast]')].filter(e => e.checkVisibility()).map(e => e.innerText);
            """, arguments: [:], in: nil, contentWorld: .page)
        #expect(seen as? [String] == shown)
    }

    /// The editor takes the copy's place only when its page is up and the frames in it have loaded, so nothing blinks. What
    /// the bar shows may be told before the page has loaded.
    @Test func theEditorIsShownOnceItsPageIsUp() async throws {
        let file = tmp().appendingPathComponent("page.html")
        try (Self.theirBar + "<iframe name='open-artifacts-shell' inert></iframe>")
            .write(to: file, atomically: true, encoding: .utf8)
        var said: [ClaudePageEditorView.Said] = []
        let page = PageEditorOpen.Result(
            view: "v", address: file.absoluteString, news: .init())
        let editor = ClaudePageEditorView(page, height: 32) { said.append($0) }
        editor.show(ClaudePageFacts(kind: "Design"), icon: nil, in: editor.web)
        func run(_ script: String) async throws -> Any? {
            try await editor.web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
        }
        try await waitFor { try await run("return !!document.querySelector('header .kelp-left')") as? Bool == true }
        #expect(said.isEmpty)
        _ = try await run("document.querySelector('iframe').inert = false")
        try await waitFor { said == [.ready] }
    }

    /// A web view is white until its page has come, which would flash in a dark window.
    @Test func aPagesTabIsntWhiteBeforeItsPageHasCome() async throws {
        let tab = ClaudePageTab(
            uri: ClaudePages.uri(folder: "/r/.kelp/artifacts/p"), app: AppModel(builtins: []))
        func webs(_ view: NSView) -> [WKWebView] {
            view.subviews.flatMap { [$0 as? WKWebView].compactMap(\.self) + webs($0) }
        }
        let web = try #require(webs(tab.view).first)
        func isPainted() -> Bool? { web.value(forKey: "drawsBackground") as? Bool }
        #expect(isPainted() == false)
        web.loadHTMLString("<p>Page", baseURL: nil)
        try await waitFor { isPainted() == true }
    }

    /// The editor's view is in its place from the start: WebKit takes a page that leaves the window for one out of
    /// sight, and an agent's new version of a canvas would come without its boards for a moment.
    @Test func theEditorsViewStaysInTheWindowAsItIsShown() async throws {
        final class Stays: NSView {
            var moves = 0
            override func viewWillMove(toWindow _: NSWindow?) { moves += 1 }
        }
        let file = tmp().appendingPathComponent("page.html"), stays = Stays()
        try (Self.theirBar + "<iframe name='open-artifacts-shell'></iframe>")
            .write(to: file, atomically: true, encoding: .utf8)
        let tab = ClaudePageTab(
            uri: ClaudePages.uri(folder: "/r/.kelp/artifacts/p"), app: AppModel(builtins: []))
        // Never put on screen.
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 600, height: 400), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = tab.view
        tab.bring(.init(view: "v", address: file.absoluteString, news: .init()))
        let web = try #require(tab.view.subviews.first { $0.alphaValue == 0 } as? WKWebView)
        web.addSubview(stays)
        stays.moves = 0
        try await waitFor { web.alphaValue == 1 }
        #expect(tab.view.subviews == [web])
        #expect(stays.moves == 0)
        #expect(web.bounds.size == tab.view.bounds.size)
        withExtendedLifetime(window) {}
    }

    /// The page's ⋯ removes the editor from this Mac. The copy is drawn under the editor before that goes, so the pane
    /// is never empty, and the bar offers the editor again.
    @Test func theEditorIsRemovedFromAPagesMenu() async throws {
        let rig = try await AppRig(files: ["page.html": "<p>one</p>"])
        defer { rig.done() }
        let root = rig.workspace.path   // as Git names it
        _ = try Artifacts.addNative(
            url: "https://claude.ai/artifact/a", title: "Plan", type: "page", root: root, session: nil,
            page: .file(rig.repo + "/page.html"))
        let folder =
            Artifacts.dir(root: root).path + "/" + (try #require(Artifacts.list(root: root).first)).slug
        // The files Kelp looks for, with nothing in them that runs.
        let home = rig.root.appendingPathComponent("page-editor")
        for piece in [PageEditorTool.package, PageEditorTool.node] {
            let file = home.appendingPathComponent(piece.name).appendingPathComponent(piece.file)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        let tab = ClaudePageTab(uri: ClaudePages.uri(folder: folder), app: rig.app)
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 600, height: 400), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = tab.view
        try await waitFor { tab.facts.editor == .here && tab.item != nil }
        let copy = try #require(tab.view.subviews.first)
        let page = tmp().appendingPathComponent("page.html")
        try (Self.theirBar + "<iframe name='open-artifacts-shell'></iframe>")
            .write(to: page, atomically: true, encoding: .utf8)
        tab.bring(.init(view: "v", address: page.absoluteString, news: .init()))
        try await waitFor { copy.superview == nil }
        let editor = try #require(tab.view.subviews.first as? WKWebView)

        let item = try #require(tab.menu()?.items.last)
        #expect(item.title == "Remove Page Editor")
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        try await waitFor { copy.superview != nil }
        #expect(tab.view.subviews == [copy, editor] && editor.alphaValue == 1)
        try await waitFor { tab.view.subviews == [copy] }
        try await waitFor { if case .missing = tab.facts.editor { true } else { false } }
        #expect(tab.facts.changes == 0)
        #expect(tab.menu()?.items.last?.title == "Copy Link")
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path).filter { $0 != "data" } == [])
        _ = await tab.close()
    }

    /// The markup of the page editor's bar (Open Artifacts 0.40.4), as far as Kelp knows it.
    private static let theirBar = """
        <body><header aria-label="Top bar"><div><button>Plan</button><span>Saved</span></div>
        <div><div><button aria-label="Share">Share</button></div><div><button aria-label="Comment, 2 open">2</button>
        <button aria-label="More comment options"></button></div><button>Ask Claude Code</button></div></header>
        """
    private final class Heard: NSObject, WKScriptMessageHandler {
        var said: [String] = []
        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            said.append(message.body as? String ?? "")
        }
    }

    @Test func onlyTheEditorsCommentButtonStaysInItsBar() async throws {
        let setup = WKWebViewConfiguration.pooled(), heard = Heard(), world = WKContentWorld.world(name: "kelp")
        setup.userContentController.add(heard, contentWorld: world, name: ClaudePageScript.handler)
        setup.userContentController.addUserScript(
            WKUserScript(
                source: ClaudePageScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 400), configuration: setup)
        web.loadHTMLString(Self.theirBar + "<iframe name='open-artifacts-shell'></iframe>", baseURL: nil)
        var facts = ClaudePageFacts(kind: "Design", place: "On claude.ai · Nov 29", agent: "Claude Code", hasChat: true)
        func run(_ script: String) async throws -> Any? {
            try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: world)
        }
        func texts() async throws -> [String] {
            let script = ClaudePageScript.show(facts, icon: nil, in: web, height: 32)
            return try await run(
                script + """
                    ; return [...document.querySelectorAll('header b, header i, header button')]
                      .filter(b => b.checkVisibility()).map(b => b.getAttribute('aria-label') ?? b.textContent);
                    """) as? [String] ?? []
        }
        try await waitFor {
            try await run("return !!window.kelpPageBar && !!document.querySelector('header')") as? Bool == true
        }
        let comments = ["Comment, 2 open", "More comment options"]
        #expect(
            try await texts() == ["Design", "On claude.ai · Nov 29"] + comments + ["Claude Code", "More Actions"])
        #expect(try await run("return document.querySelector('header').offsetHeight") as? Int == 32)

        (facts.changes, facts.newer) = (2, true)
        #expect(
            try await texts()
                == ["Design", "Newer on claude.ai", "Show It", "Send 2 Changes…"] + comments
                + ["Claude Code", "More Actions"])
        try await waitFor { heard.said == ["here", "ready"] }
        _ = try await run("for (const b of document.querySelectorAll('.kelp-right button')) b.click()")
        try await waitFor { heard.said == ["here", "ready", "newer", "send", "chat", "more"] }

        // In a narrow pane words show whole or not at all.
        web.setFrameSize(NSSize(width: 300, height: 400))
        let cut = """
            const room = document.querySelector('.kelp-left').getBoundingClientRect();
            return [...document.querySelectorAll('.kelp-left *')].map(e => e.getBoundingClientRect())
              .filter(r => r.top < room.bottom && (r.bottom > room.bottom || r.right > room.right)).length;
            """
        try await waitFor { try await run("return innerWidth") as? Int == 300 }
        #expect(try await run(cut) as? Int == 0)
        web.setFrameSize(NSSize(width: 900, height: 400))

        // The editor draws its bar again: Kelp's look comes back by itself.
        _ = try await run(
            "const b = document.querySelector('header'), n = b.cloneNode(); n.innerHTML = '<div>Plan</div><div>"
                + "<button aria-label=\"Share\">S</button><button aria-label=\"Comment\"></button></div>'; b.replaceWith(n)"
        )
        try await waitFor {
            try await run("return document.querySelectorAll('header .kelp-left, header .kelp-right').length") as? Int
                == 3
        }
    }
}
