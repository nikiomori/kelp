import AppKit
import Core
import DesignKit
import SwiftUI
import TestSupport
import Testing
import WebKit

@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import KelpKit

/// Each page an agent made is drawn once in its chat, where it changed it last. One it is changing now stays where it
/// was until then, as do all its turn changed while it isn't known which that is. A page it only read, or one on a
/// service, is a line.
@Test func aPageIsDrawnWhereItWasChangedLast() {
    func item(_ target: String) -> ArtifactItem {
        ArtifactItem(slug: target, type: "doc", title: target, created: 0, target: target)
    }
    var web = item("web")
    web.url = "https://claude.ai/artifact/a"
    func did(_ id: String, _ pages: [SessionConversation.Page]) -> SessionConversation.Turn {
        .init(id: id, role: .did, text: "", pages: pages)
    }
    func said(_ id: String) -> SessionConversation.Turn { .init(id: id, role: .user, text: id) }
    let turns = [
        said("first"), did("1", [.init(item: item("chart"), doing: .editing), .init(item: web, doing: .editing)]),
        said("second"),
        did("2", [.init(item: item("chart"), doing: .reading), .init(item: item("doc"), doing: .editing)]),
        said("third"), did("3", [.init(item: item("chart"), doing: .editing)])
    ]
    let places: [(isOn: Bool, now: String?, chart: String)] = [
        (false, nil, "3"), (true, "chart", "1"), (true, "doc", "3"), (true, nil, "1"), (false, "chart", "3")
    ]
    for (isOn, now, chart) in places {
        #expect(ChatPages.places(turns, isOn: isOn, now: now) == ["chart": chart, "doc": "2"])
    }
}

/// A page of `kind` in a project of its own, made of `files`. The project's name isn't one an address holds as it is.
private func page(_ kind: Artifacts.Kind, _ files: [String: String]) throws -> ArtifactItem {
    let folder = tmp().appendingPathComponent("Größe 100% [1]/.kelp/artifacts/p")
    let record = #"{"type":"\#(kind.rawValue)","title":"P","created":"2026-12-27T20:10:00Z","file":"\#(kind.file)"}"#
    for (name, text) in files.merging(["artifact.json": record], uniquingKeysWith: { mine, _ in mine }) {
        let file = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    return ArtifactItem(
        slug: "p", type: kind.rawValue, title: "P", created: 0, target: folder.appendingPathComponent(kind.file).path)
}

private let red = "<style>body{margin:0;height:200px;background:rgb(255,0,0)}</style>"
/// Its scene begins halfway, and comes in.
private let stage = """
    <html><body data-width="1920" data-height="1080" data-duration="4" style="margin:0"><style>
    div{position:absolute;inset:0;background:rgb(255,0,0);animation:in .8s 2s both}@keyframes in{from{opacity:0}}
    </style><div data-id="a" data-start="2" data-duration="2"></div></body></html>
    """

/// A dashboard of views this wide.
private func dashboard(_ views: Int...) -> [String: String] {
    let boards = views.enumerated().map { #"{"file":"boards/\#($0).html","row":"Views","w":\#($1)}"# }
        .joined(separator: ",")
    let files = views.indices.map { ("boards/\($0).html", red) }
    return Dictionary(uniqueKeysWithValues: files + [("canvas.json", #"{"boards":[\#(boards)]}"#)])
}
private let kinds: [(Artifacts.Kind, [String: String], Double)] = [
    (.dashboard, dashboard(600), 200), (.dashboard, dashboard(1200), 100), (.dashboard, dashboard(600, 600), 400),
    (.motion, ["motion.html": stage], 338), (.doc, ["doc.md": String(repeating: "Line\n\n", count: 60)], 400)
]

/// What is drawn is the page: a canvas is its boards and not the list of them, as large as the chat's words are wide,
/// and a dashboard's views are one under another. A page is as tall as it is, up to a limit, and of one that moves the
/// scene is seen that is on halfway.
@MainActor
@Test(arguments: kinds)
func aPagesPictureIsItsPage(kind: Artifacts.Kind, files: [String: String], tall: Double) async throws {
    let page = try page(kind, files)
    let image = try #require(
        try await ChatPageShots(folder: tmp(), wait: 60).picture(page, width: 600, dark: false), "\(kind)")
    #expect(image.size.width == 600 && abs(image.size.height - tall) <= 1, "\(image.size)")
    if kind != .doc { #expect(try isRed(image)) }
}

/// Whether a picture is red in its middle, as what is on the pages here.
@MainActor private func isRed(_ image: NSImage) throws -> Bool {
    let bits = NSBitmapImageRep(cgImage: try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
    let middle = try #require(bits.colorAt(x: bits.pixelsWide / 2, y: bits.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
    return middle.redComponent > 0.8 && middle.greenComponent < 0.3
}

/// A page too tall for its picture has no scroll bar in it. Without `noScrollBar` this fails on a Mac that always shows
/// them, as CI's do; on another with `-AppleShowScrollBars Always` after the test's arguments.
@MainActor @Test func aTallPagesPictureHasNoScrollBar() async throws {
    let page = try page(.doc, ["doc.md": String(repeating: "Line\n\n", count: 60)])
    let image = try #require(try await ChatPageShots(folder: tmp(), wait: 60).picture(page, width: 600, dark: false))
    let bits = NSBitmapImageRep(cgImage: try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
    #expect(bits.colorAt(x: bits.pixelsWide - 9, y: 9) == bits.colorAt(x: 9, y: 9))
}

/// On a card of the overview a canvas is its boards too, and not the text of its file.
@MainActor @Test func aCanvasOnACardIsItsBoards() async throws {
    let page = try page(.design, dashboard(600)), face = try #require(PageFace.read(page.target, dark: false))
    let base = URL(fileURLWithPath: page.target).deletingLastPathComponent()
    let image = await ArtifactShots(wait: 60).picture(face, base: base, key: "p", dark: false, board: true)
    #expect(try isRed(try #require(image)))
}

/// A page's picture is kept, so the next time the chat opens with it in place. The page's next version takes the place
/// of the one before, and light and dark each have theirs.
@MainActor @Test func aPagesPictureIsKeptUntilThePageChanges() async throws {
    let folder = tmp(), shots = ChatPageShots(folder: folder, wait: 60)
    var page = try page(.doc, ["doc.md": "One"])
    let kept = { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
    _ = try await shots.picture(page, width: 300, dark: false)
    let first = shots.file(page, width: 300, dark: false).lastPathComponent
    #expect(try await waitFor { try kept() == [first] })
    try FileManager.default.removeItem(atPath: page.target)
    #expect(try await shots.picture(page, width: 300, dark: false) != nil)   // from the disk: the page is gone
    #expect(try await shots.picture(page, width: 300, dark: true) == nil)
    try "Two".write(toFile: page.target, atomically: true, encoding: .utf8)
    page.modified = 1
    _ = try await shots.picture(page, width: 300, dark: false)
    let second = shots.file(page, width: 300, dark: false).lastPathComponent
    #expect(try await waitFor { try kept() == [second] })
}

/// A page still loading when its time is over (a picture that never comes) is shown as far as it is, and drawn again
/// the next time.
@MainActor @Test func aPageStillLoadingIsNotKept() async throws {
    let (server, silent) = try await serving(slow: "GET /never") { _ in "" }
    defer { server.cancel() }
    let file = tmp().appendingPathComponent("page.html"), folder = tmp()
    try "<body style=height:50px>Words<img src=\(silent)/never>".write(to: file, atomically: true, encoding: .utf8)
    let late = ArtifactItem(slug: "p", type: "page", title: "P", created: 0, target: file.path)
    #expect(try await ChatPageShots(folder: folder, wait: 1).picture(late, width: 300, dark: false) != nil)
    // One drawn after it, which is all there, is.
    let whole = try page(.doc, ["doc.md": "Words"]), shots = ChatPageShots(folder: folder, wait: 60)
    _ = try await shots.picture(whole, width: 300, dark: false)
    let kept = shots.file(whole, width: 300, dark: false).lastPathComponent
    #expect(try await waitFor { try FileManager.default.contentsOfDirectory(atPath: folder.path) == [kept] })
    // After a click it works as far as it is, too.
    let web = PageWeb(app: BareApp().app, scrolls: true, wait: 1) {}
    web.show(file.path, dark: false)
    #expect(try await waitFor { web.alphaValue == 1 })
    #expect(web.isLoading)
}

/// A refresh written in a page, to elsewhere.
private final class Refresh: WKNavigationAction {
    override var request: URLRequest { URLRequest(url: URL(fileURLWithPath: "/else.html")) }
    override var navigationType: WKNavigationType { .other }
    override var targetFrame: WKFrameInfo? { nil }
}

/// A page's picture shows the page as it is written: its script doesn't run, and a refresh takes it nowhere.
@MainActor @Test func aPagesPictureStaysOnThePage() async throws {
    let shots = ArtifactShots(wait: 60)
    let page = PageFace(
        html: "<body style='margin:0;height:50px'><script>document.body.style.height = '300px'</script>")
    #expect(try await shots.picture(page, base: tmp(), width: 300, dark: false)?.size.height == 50)
    let web = PageWeb(app: BareApp().app, scrolls: true) {}
    let goes = await withCheckedContinuation { said in
        shots.webView(web, decidePolicyFor: Refresh(), preferences: .init()) { goes, _ in said.resume(returning: goes) }
    }
    #expect(goes == .cancel)
}

/// A page as its chat holds it.
private struct Shown: View {
    let item: ArtifactItem, app: AppModel, open: () -> Void
    @State private var sight = ListedPages.Sight.still
    var body: some View { PageInChat(item: item, app: app, open: open, sight: $sight).frame(width: 300) }
}

@MainActor private func press(_ code: UInt16, _ letter: String, on view: NSView) throws {
    let key = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: letter,
            charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code))
    view.keyDown(with: key)
}

/// A window for `view` that nobody sees.
@MainActor private func window(_ view: NSView) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: .borderless, backing: .buffered,
        defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = view
    return window
}

/// A chat can have many pages. One takes the room its picture had, and is drawn once the chat is scrolled near it, in
/// the look the chat has then. What the chat shows under it stays where it is.
@MainActor @Test func aPageIsDrawnOnceItIsNear() async throws {
    let app = BareApp().app, folder = tmp(), shots = app.part { ChatPageShots(folder: folder, wait: 60) }
    let far = try page(.doc, ["doc.md": "Far"]), near = try page(.doc, ["doc.md": "Near"])
    func chat() throws -> (view: NSView, window: NSWindow, scroll: NSScrollView) {
        let view = NSHostingView(
            rootView: ScrollView {
                VStack {
                    Shown(item: far, app: app) {}
                    Color.clear.frame(height: 2000)
                    Shown(item: near, app: app) {}
                }
            }.defaultScrollAnchor(.bottom))
        let window = window(view)
        window.appearance = NSAppearance(named: .aqua)
        view.layoutSubtreeIfNeeded()
        return (view, window, try #require(view.allSubviews(of: NSScrollView.self).first))
    }
    func isKept(_ page: ArtifactItem, dark: Bool = false) -> Bool {
        FileManager.default.fileExists(atPath: shots.file(page, width: 300, dark: dark).path)
    }
    let first = try chat()
    func isDrawn(_ page: ArtifactItem, dark: Bool = false) async throws -> Bool {
        try await waitFor(60) {
            first.view.layoutSubtreeIfNeeded()
            return isKept(page, dark: dark)
        }
    }
    #expect(try await isDrawn(near))
    #expect(!isKept(far))   // the first to be drawn, had it been asked for
    let tall = { (scroll: NSScrollView) in scroll.documentView?.frame.height ?? 0 }
    let toEnd = { tall(first.scroll) - first.scroll.contentView.bounds.minY }
    first.scroll.contentView.scroll(to: NSPoint(x: 0, y: Metrics.chatPage + 200))
    first.scroll.reflectScrolledClipView(first.scroll.contentView)
    let seen = toEnd()
    #expect(try await isDrawn(far))
    #expect(
        try await waitFor {
            first.view.layoutSubtreeIfNeeded()
            return tall(first.scroll) < 2300
        })
    #expect(toEnd() == seen)
    first.window.appearance = NSAppearance(named: .darkAqua)
    #expect(try await isDrawn(far, dark: true))
    #expect(!isKept(near, dark: true))
    // After Kelp was opened again, the chat is as tall from the start.
    shots.shown.removeAllObjects()
    let again = try chat()
    #expect(
        try await waitFor {
            again.view.layoutSubtreeIfNeeded()
            return tall(again.scroll) == tall(first.scroll)
        })
}

/// A chat that shows `view` for a page.
@MainActor private func chatOfPages(_ view: @escaping @MainActor (ArtifactItem) -> AnyView) -> ChatModel {
    let pages = Builtin("test.pages", "Pages", "", icon: "doc") { _ in
        Contributions(
            pages: ListedPages(open: { _, _ in }, menu: { _, _ in NSMenu() }) { item, _, _ in view(item) })
    }
    _ = testHome
    let app = AppModel(builtins: [pages])
    app.extensions.reload()
    return ChatModel(id: "a", app: app)
}
/// The page those chats have, as it was changed at `version`.
private func pageAt(_ version: Double) -> SessionConversation.Page {
    .init(
        item: .init(slug: "p", type: "doc", title: "P", created: 0, target: "/p/doc.md", modified: version),
        doing: .editing)
}
extension ChatModel {
    /// The agent works on the page at `target`, or on none. With a `status`: on one not known yet, or it asks.
    fileprivate func works(on target: String?, _ status: AgentStatus? = nil) {
        var session = Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")
        session.status = status ?? (target == nil ? .done : .working)
        session.page = target.map { SessionPage(target: $0, doing: .editing, at: Date()) }
        if status == .waiting { session.questions = [SessionQuestion(question: "Which?", options: [])] }
        app.sessions = [session]
    }
}

/// What a card asks to be drawn.
@MainActor private final class Asked { var versions: [Double?] = [] }

/// While the agent works on a page, the picture from before stays as it was: also before its hook has said which page
/// it is, and while it waits for an answer. What it made is drawn once it is done.
@MainActor @Test func aPageWorkedOnKeepsItsPicture() async throws {
    let asked = Asked()
    let model = chatOfPages { item in
        asked.versions.append(item.modified)
        return AnyView(Color.clear)
    }
    func card(_ version: Double) -> ChatPageCard {
        ChatPageCard(page: pageAt(version), model: model)
    }
    model.works(on: nil)
    let view = NSHostingView(rootView: card(1)), window = window(view)
    func asks(_ isDone: () -> Bool) async throws -> Bool {
        try await waitFor {
            view.layoutSubtreeIfNeeded()
            return isDone()
        }
    }
    #expect(try await asks { asked.versions.last == 1 })
    let turns = ["1", "3"].flatMap { id -> [SessionConversation.Turn] in
        [.init(id: id, role: .user, text: "Do it"), .init(id: id + "a", role: .did, text: "", pages: [pageAt(1)])]
    }
    model.show(.init(turns: turns, more: false, known: true))
    let works: [(page: String?, status: AgentStatus)] = [
        (nil, .working), ("/p/doc.md", .working), ("/p/doc.md", .waiting)
    ]
    for (index, now) in works.enumerated() {
        model.works(on: now.page, now.status)
        let before = asked.versions.count
        view.rootView = card(Double(index + 2))
        #expect(try await asks { asked.versions.count > before })
        #expect(model.drawnPages == ["/p/doc.md": "1a"])
    }
    model.works(on: nil)
    #expect(model.drawnPages == ["/p/doc.md": "3a"])
    view.rootView = card(9)
    #expect(try await asks { asked.versions.last == 9 })
    #expect(Set(asked.versions) == [1, 9] && window.contentView === view)
}

/// A click on a page's picture puts the page itself in its place until it is left, and is then let go of. A review
/// opens in its tab instead.
@MainActor @Test(arguments: [Artifacts.Kind.doc, .review])
func aClickPutsThePageInItsPicturesPlace(kind: Artifacts.Kind) async throws {
    let app = BareApp().app, item = try page(kind, [kind.file: "Words"])
    _ = app.part { ChatPageShots(folder: tmp(), wait: 60) }
    var opened = 0
    let view = NSHostingView(rootView: Shown(item: item, app: app) { opened += 1 }), window = window(view)
    func live(_ view: NSView) -> PageWeb? {
        view as? PageWeb ?? view.subviews.lazy.compactMap { live($0) }.first
    }
    func click() throws { try #require(spoken(in: view).first { $0.spokenWords == "P" }).spokenPress() }
    func waits(_ isDone: () -> Bool) async throws -> Bool {
        try await waitFor(60) {
            view.layoutSubtreeIfNeeded()
            return isDone()
        }
    }
    view.layoutSubtreeIfNeeded()
    try click()   // there is no picture yet, whose place the page could take
    #expect(opened == (kind == .review ? 1 : 0))
    guard kind != .review else { return }
    #expect(try await waits { view.fittingSize.height < Metrics.chatPage })
    #expect(live(view) == nil)
    try click()
    #expect(try await waits { live(view) != nil })
    weak var web: PageWeb?
    web = live(view)
    try press(53, "\u{1B}", on: try #require(web))
    #expect(try await waitFor { live(view) == nil && web == nil })
    #expect(window.contentView === view)
    // Changed again, it has a card further down, which has the older picture until the new one is made.
    var changed = item
    changed.modified = 1
    let next = NSHostingView(rootView: Shown(item: changed, app: app) {})
    #expect(next.fittingSize.height == view.fittingSize.height)
}

/// Over a page that is all in sight the wheel scrolls the chat, over a taller one the page.
@MainActor @Test(arguments: [false, true]) func theWheelScrollsWhatHasMore(scrolls: Bool) throws {
    final class Chat: NSView {
        var turned = false
        override func scrollWheel(with event: NSEvent) { turned = true }
    }
    let chat = Chat(), web = PageWeb(app: BareApp().app, scrolls: scrolls) {}
    chat.addSubview(web)
    let turn = CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 50, wheel2: 0, wheel3: 0)
    web.scrollWheel(with: try #require(turn.flatMap(NSEvent.init(cgEvent:))))
    #expect(chat.turned == !scrolls)
}

/// What a chat shows for a page here.
private struct Plate: NSViewRepresentable {
    final class Inside: NSView {}
    func makeNSView(context: Context) -> Inside { Inside() }
    func updateNSView(_ view: Inside, context: Context) {}
}

extension OneAtATime {
    /// A page's card is the same once the turn is over, whatever is done in it then. Changed in a later turn, the page
    /// is drawn there. For a user who reads further up at that moment the older one stays too, as the words under it
    /// would move without it, until they are back at the chat's end.
    @Test func aPagesCardOutlastsItsTurn() async throws {
        typealias Turn = SessionConversation.Turn
        let model = chatOfPages { _ in AnyView(Plate().frame(height: Metrics.chatPage)) }
        var turns: [Turn] = []
        func says(_ more: Turn...) {
            turns += more
            model.show(.init(turns: turns, more: false, known: true))
        }
        func asks(_ id: String) -> Turn { .init(id: id, role: .user, text: "Do it") }
        func changes(_ id: String) -> Turn {
            .init(id: id, role: .did, text: "", pages: [pageAt(1)])
        }
        func answers(_ id: String) -> Turn {
            var turn = Turn(id: id, role: .agent, text: (0..<60).map { "Line \($0)" }.joined(separator: "\n\n"))
            turn.ended = Date()
            return turn
        }
        model.works(on: "/p/other.md")
        says(asks("1"), changes("2"))
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: model.app), field: ChatField.Handle()))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        view.sizingOptions = []
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let scroll = try #require(view.allSubviews(of: NSScrollView.self).max { $0.frame.height < $1.frame.height })
        let tall = { scroll.documentView?.frame.height ?? 0 }, toEnd = { tall() - scroll.documentVisibleRect.maxY }
        func plates() -> [NSView] {
            view.layoutSubtreeIfNeeded()
            return view.allSubviews(of: Plate.Inside.self)
        }
        /// Turns the wheel as a hand does: again when the page didn't follow.
        func wheel(_ points: Int32, _ isThere: () -> Bool) async throws -> Bool {
            var turned = Date.distantPast
            return try await waitFor(10) {
                if isThere() { return true }
                guard Date().timeIntervalSince(turned) > 1 else { return false }
                turned = Date()
                let turn = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: points, wheel2: 0, wheel3: 0)
                scroll.scrollWheel(with: try #require(turn.flatMap(NSEvent.init(cgEvent:))))
                return false
            }
        }
        #expect(try await waitFor { plates().count == 1 })
        let first = try #require(plates().first)
        model.works(on: nil)
        says(answers("3"))
        #expect(try await waitFor { plates().count == 1 && tall() > 1500 })
        #expect(plates().first === first)

        model.works(on: "/p/doc.md")
        says(asks("4"), changes("5"))
        #expect(try await waitFor { plates() == [first] && toEnd() < 2 })
        #expect(try await wheel(500) { toEnd() > 300 && !model.leftPages.isEmpty })   // the chat has seen it
        let place = { first.convert(first.bounds, to: scroll.contentView).maxY - scroll.documentVisibleRect.minY }
        let before = place()
        #expect(before < 0)   // what is seen is under it
        model.works(on: nil)
        says(answers("6"))
        #expect(try await waitFor { plates().count == 2 && toEnd() > 1500 })
        #expect(plates().contains(first) && abs(place() - before) < 1)
        #expect(try await wheel(-9000) { !plates().contains(first) })
        #expect(try await waitFor { plates().count == 1 && toEnd() < 2 })
    }

    /// The page works in its picture's place without its own scripts and the user's sign-ins, has the keys, and is left
    /// by Esc, or by a click elsewhere once the button is up.
    @Test func aPageInTheChatIsClosedOffAndLeft() async throws {
        let app = BareApp().app, page = tmp().appendingPathComponent("page.html")
        try "Words<script>document.title = 'ran'</script>".write(to: page, atomically: true, encoding: .utf8)
        var left = 0
        let field = NSTextField(string: ""), web = PageWeb(app: app, scrolls: true) { left += 1 }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: .titled, backing: .buffered,
            defer: false)   // a press is this window's by its number
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        let before = window.firstResponder
        web.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        window.contentView?.addSubview(web)
        #expect(window.firstResponder === web && web.alphaValue == 0)
        web.show(page.path, dark: false)
        #expect(try await waitFor { web.alphaValue == 1 })
        #expect(!web.configuration.websiteDataStore.isPersistent)
        #expect(try await web.evaluateJavaScript("document.title", contentWorld: .defaultClient) as? String == "")

        func mouse(_ type: NSEvent.EventType, _ x: Double) throws {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 50), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            web.pressed(event)
        }
        try mouse(.leftMouseDown, 100)
        try mouse(.leftMouseUp, 300)   // a selection that ends outside
        try mouse(.leftMouseDown, 300)
        #expect(left == 0)
        try mouse(.leftMouseUp, 300)
        #expect(left == 1)
        try press(53, "\u{1B}", on: web)
        #expect(left == 2)
        web.removeFromSuperview()
        #expect(window.firstResponder === before)
    }
}
