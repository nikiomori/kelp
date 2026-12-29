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

/// Each page an agent made is drawn once in its chat, where it changed it last. One it is changing now stays where its
/// picture stood until then, if it had one, as do all its turn changed while it isn't known which that is. What an agent
/// changes that goes on by itself after an answer is drawn once it is done. A page it only read, or one on a service, is
/// a line.
@Test func aPageIsDrawnWhereItWasChangedLast() {
    typealias Turn = SessionConversation.Turn
    func item(_ target: String) -> ArtifactItem {
        ArtifactItem(slug: target, type: "doc", title: target, created: 0, target: target)
    }
    var web = item("web")
    web.url = "https://claude.ai/artifact/a"
    func did(_ id: String, _ pages: [SessionConversation.Page]) -> Turn {
        .init(id: id, role: .did, text: "", pages: pages)
    }
    func said(_ id: String) -> Turn { .init(id: id, role: .user, text: id) }
    let chart = SessionConversation.Page(item: item("chart"), doing: .editing)
    let turns = [
        said("first"), did("1", [chart, .init(item: web, doing: .editing)]), said("second"),
        did("2", [.init(item: item("chart"), doing: .reading), .init(item: item("doc"), doing: .editing)]),
        said("third"), did("3", [chart])
    ]
    var answer = Turn(id: "answer", role: .agent, text: "Done.")
    answer.over = true
    let woke = [said("first"), did("1", [chart]), answer, did("2", [chart])]
    func on(_ target: String, _ doing: SessionPage.Doing = .editing) -> SessionPage {
        .init(target: target, doing: doing, at: Date())
    }
    typealias Row = (turns: ArraySlice<Turn>, isOn: Bool, now: SessionPage?, stood: String?, run: String?, rests: Bool)
    let rows: [Row] = [
        (turns[...], false, nil, nil, "3", true), (turns[...], false, on("chart"), "1", "3", true),
        (turns[...], true, on("chart"), "1", "1", false), (turns[...], true, on("chart"), nil, nil, false),
        (turns[...], true, nil, "1", "1", false), (turns[...], true, on("doc"), "1", "3", true),
        (turns[...], true, on("chart"), "3", "3", false),   // it was on another page meanwhile
        // The chat hasn't read yet what it changes.
        (turns[..<5], true, on("chart"), "1", "1", false), (turns[..<5], true, on("chart", .reading), nil, "1", true),
        // An answer is over while a command goes on, which wakes the agent then.
        (woke[..<3], true, nil, nil, "1", true), (woke[...], true, nil, "1", "1", false),
        (woke[...], true, on("doc"), "1", "1", false), (woke[...], true, on("doc"), nil, nil, false),
        (woke[...], false, nil, "1", "2", true)
    ]
    for (index, row) in rows.enumerated() {
        let stood = row.stood.map { ["chart": $0] } ?? [:]
        let places = ChatPages.places(Array(row.turns), isOn: row.isOn, now: row.now, stood: stood)
        #expect(places["chart"] == ChatPages.Place(run: row.run, rests: row.rests), "row \(index)")
        #expect(places["web"] == nil)
    }
    #expect(ChatPages.places(turns, isOn: true, now: on("chart"), stood: [:])["doc"] == ChatPages.Place(run: "2"))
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

private func red(_ tall: Int) -> String {
    "<style>body{margin:0;height:\(tall)px;background:rgb(255,0,0)}</style>"
}
/// Its scene begins halfway, and comes in.
private let stage = """
    <html><body data-width="1920" data-height="1080" data-duration="4" style="margin:0"><style>
    div{position:absolute;inset:0;background:rgb(255,0,0);animation:in .8s 2s both}@keyframes in{from{opacity:0}}
    </style><div data-id="a" data-start="2" data-duration="2"></div></body></html>
    """

/// A dashboard of views this wide.
private func dashboard(_ views: Int..., tall: Int = 200) -> [String: String] {
    let boards = views.enumerated().map { #"{"file":"boards/\#($0).html","row":"Views","w":\#($1)}"# }
        .joined(separator: ",")
    let files = views.indices.map { ("boards/\($0).html", red(tall)) }
    return Dictionary(uniqueKeysWithValues: files + [("canvas.json", #"{"boards":[\#(boards)]}"#)])
}
private let kinds: [(Artifacts.Kind, [String: String], Double)] = [
    (.dashboard, dashboard(600), 200), (.dashboard, dashboard(1200), 100), (.dashboard, dashboard(600, 600), 400),
    (.dashboard, dashboard(600, tall: 900), 400), (.motion, ["motion.html": stage], 338),
    (.doc, ["doc.md": String(repeating: "Line\n\n", count: 60)], 400)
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

/// Whether a picture is red in its middle and to its right edge, as what is on the pages here. A Mac that always shows
/// scroll bars, as CI's do, would keep room for one there (here: `-AppleShowScrollBars Always` after the test's
/// arguments).
@MainActor private func isRed(_ image: NSImage) throws -> Bool {
    let bits = NSBitmapImageRep(cgImage: try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
    return try [bits.pixelsWide / 2, bits.pixelsWide - 9].allSatisfy { x in
        let seen = try #require(bits.colorAt(x: x, y: bits.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
        return seen.redComponent > 0.8 && seen.greenComponent < 0.3
    }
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
    let item: ArtifactItem, app: AppModel
    var rests = true
    let open: () -> Void
    @State private var sight = ListedPages.Sight.empty
    var body: some View { PageInChat(item: item, rests: rests, app: app, open: open, sight: $sight).frame(width: 300) }
}

@MainActor func press(_ code: UInt16, _ letter: String, on view: NSView) throws {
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

/// A chat that shows `view` for a page, which is told whether the page is at rest.
@MainActor private func chatOfPages(
    _ view: @escaping @MainActor (ArtifactItem, _ rests: Bool, _ sight: Binding<ListedPages.Sight>) -> AnyView
) -> ChatModel {
    let pages = Builtin("test.pages", "Pages", "", icon: "doc") { _ in
        Contributions(
            pages: ListedPages(open: { _, _ in }, menu: { _, _ in NSMenu() }) { item, _, rests, sight in
                view(item, rests, sight)
            })
    }
    _ = testHome
    let app = AppModel(builtins: [pages])
    app.extensions.reload()
    return ChatModel(id: "a", app: app)
}
/// The page those chats have, as it was changed at `version`.
private func pageAt(_ version: Double, _ target: String = "/p/doc.md") -> SessionConversation.Page {
    .init(
        item: .init(slug: "p", type: "doc", title: "P", created: 0, target: target, modified: version), doing: .editing)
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

/// The versions of a page a card showed, and whether each may be drawn.
@MainActor private final class Asked { var versions: [(at: Double?, rests: Bool)] = [] }

/// While the agent works on a page, the picture from before stays as it was: also before its hook has said which page
/// it is, and while it waits for an answer. What it made is drawn once it is done.
@MainActor @Test func aPageWorkedOnKeepsItsPicture() async throws {
    let asked = Asked()
    let model = chatOfPages { item, rests, sight in
        asked.versions.append((item.modified, rests))
        return AnyView(Color.clear.onAppear { sight.wrappedValue = .still })
    }
    func card(_ version: Double) -> ChatPageCard {
        ChatPageCard(page: pageAt(version), model: model)
    }
    let turns = ["1", "3"].flatMap { id -> [SessionConversation.Turn] in
        [.init(id: id, role: .user, text: "Do it"), .init(id: id + "a", role: .did, text: "", pages: [pageAt(1)])]
    }
    model.works(on: nil)
    model.show(.init(turns: Array(turns.prefix(2)), more: false, known: true))
    let view = NSHostingView(rootView: card(1)), window = window(view)
    func asks(_ version: Double, rests: Bool) async throws -> Bool {
        try await waitFor {
            view.layoutSubtreeIfNeeded()
            return asked.versions.last.map { $0.at == version && $0.rests == rests } == true
        }
    }
    let place = { model.drawnPages["/p/doc.md"]?.run }
    #expect(try await asks(1, rests: true))
    #expect(try await waitFor { model.stoodPages == ["/p/doc.md": "1a"] })
    model.works(on: nil, .working)
    model.show(.init(turns: turns, more: false, known: true))
    let works: [(page: String?, status: AgentStatus)] = [
        (nil, .working), ("/p/doc.md", .working), ("/p/doc.md", .waiting)
    ]
    for (index, now) in works.enumerated() {
        model.works(on: now.page, now.status)
        view.rootView = card(Double(index + 2))
        #expect(try await asks(Double(index + 2), rests: false))
        #expect(place() == "1a")
    }
    model.works(on: nil)
    #expect(place() == "1a")   // until the turn's end is read
    model.show(.init(turns: turns + [answers("3b", lines: 1)], more: false, known: true))
    #expect(place() == "3a")
    view.rootView = card(9)
    #expect(try await asks(9, rests: true))
    #expect(Set(asked.versions.filter { $0.rests }.map { $0.at }) == [1, 9] && window.contentView === view)
}

/// No picture is made of a page while its agent works on it.
@MainActor @Test func aPageAtWorkIsNotDrawn() async throws {
    let app = BareApp().app, shots = app.part { ChatPageShots(folder: tmp(), wait: 60) }
    let works = try page(.doc, ["doc.md": "Half"]), others = try ["Whole", "Too"].map { try page(.doc, ["doc.md": $0]) }
    func pages(_ count: Int, rests: Bool) -> some View {
        VStack {
            Shown(item: works, app: app, rests: rests) {}
            ForEach(others.prefix(count), id: \.target) { Shown(item: $0, app: app) {} }
        }
    }
    let view = NSHostingView(rootView: pages(1, rests: false)), window = window(view)
    func isDrawn(_ page: ArtifactItem) -> Bool {
        view.layoutSubtreeIfNeeded()
        return shots.shown.object(forKey: "\(page.target) light" as NSString) != nil
    }
    window.appearance = NSAppearance(named: .aqua)
    #expect(try await waitFor(60) { isDrawn(others[0]) })
    view.rootView = pages(2, rests: false)
    #expect(try await waitFor(60) { isDrawn(others[1]) })
    // One is drawn after the other, and it would have been asked for before the last.
    #expect(!isDrawn(works))
    view.rootView = pages(2, rests: true)
    #expect(try await waitFor(60) { isDrawn(works) })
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

/// What a chat shows for a page here, as tall as the page's version says, and cut to that as its card is. It can be
/// worked in.
private struct Plate: NSViewRepresentable {
    let sight: Binding<ListedPages.Sight>
    final class Inside: NSView {
        var sight: Binding<ListedPages.Sight>?
        override var acceptsFirstResponder: Bool { true }
        /// A click puts the user in the page, or takes them out of it.
        func click(isIn: Bool) {
            window?.makeFirstResponder(isIn ? self : nil)
            sight?.wrappedValue = isIn ? .live : .still
        }
    }
    func makeNSView(context: Context) -> Inside { Inside() }
    func updateNSView(_ view: Inside, context: Context) { view.sight = sight }
}

private func asks(_ id: String) -> SessionConversation.Turn { .init(id: id, role: .user, text: "Do it") }
private func did(_ id: String, _ pages: SessionConversation.Page...) -> SessionConversation.Turn {
    .init(id: id, role: .did, text: "Ran 1 command", pages: pages.isEmpty ? nil : pages)
}
/// An answer that is over, as the agent says itself.
private func answers(_ id: String, lines: Int = 60) -> SessionConversation.Turn {
    let text = (0..<lines).map { "Line \($0)" }.joined(separator: "\n\n")
    var turn = SessionConversation.Turn(id: id, role: .agent, text: text)
    (turn.ended, turn.over) = (Date(), true)
    return turn
}

/// A chat with plates for pages, in a window nobody sees.
@MainActor private final class PlateChat {
    typealias Turn = SessionConversation.Turn
    let model: ChatModel, window: NSWindow, view: NSView, scroll: NSScrollView
    private var turns: [Turn]

    /// It opens with `turns`, while the agent works on the page at `target`, or on none.
    init(_ turns: Turn..., on target: String? = nil) throws {
        let model = chatOfPages { item, _, sight in
            AnyView(
                Plate(sight: sight).frame(height: CGFloat(item.modified ?? 0)).clipped()
                    .onAppear { sight.wrappedValue = .still })
        }
        model.works(on: target)
        model.show(.init(turns: turns, more: false, known: true))
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: model.app), field: ChatField.Handle()))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        view.sizingOptions = []
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        scroll = try #require(view.allSubviews(of: NSScrollView.self).max { $0.frame.height < $1.frame.height })
        (self.model, self.view, self.turns) = (model, view, turns)
    }

    /// The agent goes on with `more`, of which a turn that is there already takes the place of that one.
    func says(_ more: Turn...) {
        for turn in more {
            if let index = turns.firstIndex(where: { $0.id == turn.id }) {
                turns[index] = turn
            } else {
                turns.append(turn)
            }
        }
        model.show(.init(turns: turns, more: false, known: true))
    }

    var plates: [Plate.Inside] {
        view.layoutSubtreeIfNeeded()
        return view.allSubviews(of: Plate.Inside.self)
    }
    var tall: CGFloat {
        view.layoutSubtreeIfNeeded()
        return scroll.documentView?.frame.height ?? 0
    }
    var toEnd: CGFloat { tall - scroll.documentVisibleRect.maxY }
    /// How far below the top of what is seen a plate ends.
    func place(of plate: NSView) -> CGFloat {
        view.layoutSubtreeIfNeeded()
        return plate.convert(plate.bounds, to: scroll.contentView).maxY - scroll.documentVisibleRect.minY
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
}

extension OneAtATime {
    /// A page's card is the same once the turn is over, whatever is done in it then. Changed in a later turn, the page
    /// is drawn there. For a user who reads further up at that moment the older one stays too, as the words under it
    /// would move without it, until they are back at the chat's end.
    @Test func aPagesCardOutlastsItsTurn() async throws {
        let page = pageAt(Metrics.chatPage)
        let chat = try PlateChat(asks("1"), did("2", page), on: "/p/other.md")
        #expect(try await waitFor { chat.plates.count == 1 && !chat.model.stoodPages.isEmpty })
        let first = try #require(chat.plates.first)
        chat.model.works(on: "/p/doc.md")   // back to it
        let before = chat.tall
        chat.says(.init(id: "2a", role: .agent, text: "Nearly there."))
        #expect(try await waitFor { chat.tall > before })
        #expect(chat.plates == [first])
        chat.model.works(on: nil)
        chat.says(answers("3"))
        #expect(try await waitFor { chat.plates.count == 1 && chat.tall > 1500 })
        #expect(chat.plates.first === first)

        chat.model.works(on: "/p/doc.md")
        chat.says(asks("4"), did("5", page))
        #expect(try await waitFor { chat.plates == [first] && chat.toEnd < 2 })
        // The chat has seen it.
        #expect(try await chat.wheel(500) { chat.toEnd > 300 && !chat.model.leftPages.isEmpty })
        let place = chat.place(of: first)
        #expect(place < 0)   // what is seen is under it
        chat.model.works(on: nil)
        chat.says(answers("6"))
        #expect(try await waitFor { chat.plates.count == 2 && chat.toEnd > 1500 })
        #expect(chat.plates.contains(first) && abs(chat.place(of: first) - place) < 1)
        #expect(try await chat.wheel(-9000) { !chat.plates.contains(first) })
        #expect(try await waitFor { chat.plates.count == 1 && chat.toEnd < 2 })
    }

    /// An answer's page keeps its card while a command of the agent's goes on after it, and when that wakes the agent.
    /// What it changes then is drawn once, when it is done.
    @Test func aPagesCardOutlastsAWakeUp() async throws {
        let page = pageAt(100), chat = try PlateChat(asks("1"), did("2", page), on: "/p/doc.md")
        chat.says(answers("3", lines: 3))   // its hook's word of the page is still there
        #expect(try await waitFor { chat.plates.count == 1 && !chat.model.stoodPages.isEmpty })
        let first = try #require(chat.plates.first)
        let steps: [(on: String?, turn: SessionConversation.Turn)] = [
            (nil, did("4")), ("/p/doc.md", did("5", page)), ("/p/other.md", did("6"))
        ]
        for (target, turn) in steps {
            let before = chat.tall
            chat.model.works(on: target, .working)
            chat.says(.init(id: turn.id + "a", role: .agent, text: "I go on."), turn)
            #expect(try await waitFor { chat.tall > before })
            #expect(chat.plates == [first], "\(turn.id)")
        }
        chat.model.works(on: nil)
        chat.says(answers("7", lines: 3))
        #expect(try await waitFor { chat.plates.count == 1 && chat.plates != [first] && chat.toEnd < 2 })
    }

    /// In a chat opened while the agent works on its page, there is no card for it: its picture from before isn't known.
    /// It comes once the page rests.
    @Test func aPageAtWorkHasNoCardInAChatOpenedThen() async throws {
        let page = pageAt(100)
        let chat = try PlateChat(
            asks("1"), did("2", page), answers("3"), asks("4"),
            did("5", page), on: "/p/doc.md")
        #expect(try await waitFor { chat.tall > 1500 && chat.toEnd < 2 })
        #expect(chat.plates.isEmpty)
        chat.model.works(on: nil)
        chat.says(answers("6", lines: 3))
        #expect(try await waitFor { chat.plates.count == 1 && chat.toEnd < 2 })
    }

    /// The chat doesn't follow its end while the user works in a page they see, however little is said at a time, and
    /// the page stays there when it was changed again and is drawn further down. Once the user has left it at the end,
    /// or is back there without it, the end is followed again.
    @Test(arguments: [(left: false, changed: false), (false, true), (true, false)])
    func aPageInUseStaysWhereItIs(left: Bool, changed: Bool) async throws {
        let page = pageAt(100),
            chat = try PlateChat(
                asks("1"), answers("2"), asks("3"),
                did("4", page, pageAt(20, "/p/small.md")), answers("5", lines: 1))
        #expect(try await waitFor { chat.plates.count == 2 && chat.toEnd < 2 })
        let used = try #require(chat.plates.first { $0.frame.height == 100 })
        used.click(isIn: true)
        let place = chat.place(of: used), tall = chat.tall
        #expect(used.visibleRect.intersection(used.bounds).height > 0)
        chat.says(did("4", page, pageAt(30, "/p/small.md")))
        #expect(try await waitFor { abs(chat.tall - tall - 10) < 1 })   // too little to be away from the end
        if left { used.click(isIn: false) }
        chat.says(asks("6"), changed ? did("7", page) : did("7"), answers("8"))
        #expect(try await waitFor { chat.tall > tall + 1000 && (chat.toEnd < 2) == left })
        guard !left else { return }
        #expect(chat.plates.contains(used) && abs(chat.place(of: used) - place) < 1)
        #expect(chat.window.firstResponder === used)
        #expect(try await chat.wheel(-9000) { chat.toEnd < 2 && !chat.model.holds })
        chat.says(asks("9"), answers("10"))
        #expect(try await waitFor { chat.tall > tall + 2000 && chat.toEnd < 2 })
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
