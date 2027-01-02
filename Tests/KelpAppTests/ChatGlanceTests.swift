import AppKit
import Core
import DesignKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// A chat with one text in it, in a field as SwiftUI makes them for Kelp (`ChatSelectionTests` says why by hand).
@MainActor private struct Rig {
    let window: NSWindow, host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300)), field: NSTextField
    let model: ChatModel, glance: ChatGlance
    static let page = "https://a.example/docs"

    init(cwd: String = "/tmp") {
        let words = NSMutableAttributedString(string: "See the guide to retries and Queue.swift, or write.")
        for (part, link) in [
            ("the guide to retries", Self.page), ("Queue.swift", "file://\(cwd)/Queue.swift#L20"),
            ("write", "mailto:a@b.c")
        ] {
            words.addAttribute(
                .link, value: URL(string: link) as Any, range: (words.string as NSString).range(of: part))
        }
        words.addAttribute(.font, value: NSFont.systemFont(ofSize: 13), range: NSRange(0..<words.length))
        field = NSTextField(labelWithAttributedString: words)
        (field.isSelectable, field.maximumNumberOfLines, field.lineBreakMode) = (true, 0, .byWordWrapping)
        field.frame = NSRect(x: 20, y: 100, width: 110, height: 100)   // “See the guide to / retries and …”
        host.addSubview(field)
        window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let app = BareApp().app
        app.extensions.reload()   // what brings the pages
        app.sessions = [Session(id: "s", cwd: cwd, command: "claude", agent: "claude")]
        model = ChatModel(id: "s", app: app)
        glance = ChatGlance(model, in: host)
    }

    /// The pointer moves to a word, as macOS tells it.
    func point(_ word: String) throws {
        let move = try #require(
            NSEvent.mouseEvent(
                with: .mouseMoved, location: place(word), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        for area in host.trackingAreas { (area.owner as? NSResponder)?.mouseMoved(with: move) }
    }

    /// The middle of a word, in the window.
    func place(_ word: String) -> NSPoint {
        let text = ChatSelectionView.Laid(field), range = (field.stringValue as NSString).range(of: word)
        let rect = text.layout.boundingRect(
            forGlyphRange: text.layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: text.box)
        return field.convert(rect.spot, to: nil)
    }
}

@MainActor @Test func theLinkUnderThePointer() throws {
    let rig = Rig()
    let first = try #require(ChatGlance.link(at: rig.place("guide"), in: rig.host))
    let second = try #require(ChatGlance.link(at: rig.place("retries"), in: rig.host))
    // The window stands by the line of the link that the pointer is on.
    #expect(first == second && first.url.absoluteString == Rig.page && first.rect.maxY <= second.rect.minY + 1)
    #expect(first.rect.minX > second.rect.minX && first.rect.contains(rig.field.convert(rig.place("guide"), from: nil)))
    #expect(ChatGlance.link(at: rig.place("See"), in: rig.host) == nil)
    #expect(ChatGlance.link(at: NSPoint(x: 300, y: 20), in: rig.host) == nil)
    // Something over the chat has the pointer.
    let over = NSView(frame: rig.host.bounds)
    let all = NSView(frame: rig.host.frame)
    rig.window.contentView = all
    all.addSubview(rig.host)
    #expect(ChatGlance.link(at: rig.place("guide"), in: rig.host) != nil)
    all.addSubview(over)
    #expect(ChatGlance.link(at: rig.place("guide"), in: rig.host) == nil)
}

@MainActor @Test func whatALinkShows() async throws {
    let folder = tmp()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try (1...40).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        .write(to: folder.appendingPathComponent("Queue.swift"), atomically: true, encoding: .utf8)
    let model = Rig(cwd: folder.path).model
    for link in ["file://\(folder.path)/Queue.swift#L20", "./Queue.swift:20"] {
        let url = try #require(URL(string: link))
        guard case .file(let file, let address) = await model.look(at: url) else {
            return #expect(Bool(false), "\(link) isn't a file")
        }
        #expect(address == "Queue.swift:20" && file.line == 20 && file.lines.compactMap(\.number) == Array(14...31))
    }
    let page = try #require(URL(string: Rig.page))
    try #require(model.app.workbench.takesLinks)
    guard case .page(_, let address) = await model.look(at: page) else {
        return #expect(Bool(false), "a web link isn't a page")
    }
    #expect(address == "a.example/docs")
    for link in ["mailto:a@b.c", "kelp://session/s", "file://\(folder.path)/gone.swift", "file://\(folder.path)"] {
        let url = try #require(URL(string: link))
        #expect(await model.look(at: url) == nil, "\(link)")
    }
}

/// What an address can carry out of the project isn't sent by a pointer that rests: the address shows, all of it.
@MainActor
@Test(arguments: [
    ("https://a.example/docs", true), ("https://a.example/docs#part", true), ("https://a.example/?d=key", false),
    ("https://a.example/docs?", false), ("https://key@a.example/", false), ("http://localhost:3000/a?once=1", false)
])
func aLinkThatCarriesSomethingIsntOpened(link: String, opens: Bool) async throws {
    let model = Rig().model, url = try #require(URL(string: link))
    switch await model.look(at: url) {
    case .page: #expect(opens)
    case .unopened(let address): #expect(!opens && address == link)
    default: Issue.record("nothing shows")
    }
}

/// On a server's project `localhost` is the server, by any of its names.
@MainActor @Test func aServersOwnPagesDontShow() async throws {
    let folder = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: folder.appendingPathComponent(RemoteHost.marker))
    let model = Rig(cwd: folder.path).model
    for host in ["localhost", "127.0.0.1", "[::1]", "0.0.0.0"] {
        let url = try #require(URL(string: "http://\(host):3000/"))
        #expect(await model.look(at: url) == nil, "\(host)")
    }
    let page = try #require(URL(string: Rig.page))
    #expect(await model.look(at: page) != nil)
}

/// Every line keeps its place, empty ones too, and a line far longer than the window is cut.
@MainActor @Test func aFilesLinesInColour() {
    let lines = ["func a() {", "", "    return\r", "}", String(repeating: "x", count: 9000)]
    let inked = ChatGlanceFile.inked(lines, "swift").map { String($0.characters) }
    #expect(inked == ["func a() {", "", "    return", "}", String(repeating: "x", count: 400)])
}

extension OneAtATime {
    /// It opens over the link once the pointer rests there, takes nothing from the pointer, and is gone as soon as that
    /// leaves. After a click it stays away until the pointer comes back.
    @MainActor @Test func aLinksWindowComesAndGoes() async throws {
        let folder = tmp()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "import Foundation\n".write(
            to: folder.appendingPathComponent("Queue.swift"), atomically: true, encoding: .utf8)
        let rig = Rig(cwd: folder.path), glance = rig.glance
        rig.window.orderFront(nil)   // drawn at alpha 0 in a test run (unseen.c)
        defer { rig.window.close() }
        try rig.point("Queue")
        #expect(!glance.card.isShown)
        #expect(try await waitFor(5) { glance.card.isShown })
        let card = try #require(glance.card.popover.contentViewController?.view.window)
        #expect(card.ignoresMouseEvents && card.frame.width == 440)
        try rig.point("Queue")
        #expect(glance.card.isShown)
        glance.card.close()   // a click
        try rig.point("Queue")
        let later = HoverPopover()   // waits longer than one that was just up would
        var isLater = false
        later.open { isLater = true }
        #expect(try await waitFor(5) { isLater })
        #expect(!glance.card.isShown)
        try rig.point("See")
        try rig.point("Queue")
        #expect(try await waitFor(5) { glance.card.isShown })
        try rig.point("See")
        #expect(!glance.card.isShown && glance.card.popover.contentViewController == nil)
        // The words move from under a pointer that rests.
        try rig.point("Queue")
        #expect(try await waitFor(5) { glance.card.isShown })
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: rig.host)
        #expect(!glance.card.isShown)
    }

    @MainActor @Test func aPageIsShownSmall() async throws {
        let site = try await LoginSite(secure: false)
        defer { site.stop() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 278), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)   // drawn at alpha 0 in a test run (unseen.c)
        defer { window.close() }
        let home = try #require(URL(string: site.origin + "/home")),
            off = try #require(URL(string: "http://localhost:1/"))
        let page = PagePreview(home, size: ChatGlance.page, ground: .black)
        window.contentView = page
        #expect(page.state == .loading)
        #expect(try await waitFor(20) { page.state == .shown })
        page.layoutSubtreeIfNeeded()
        // Laid out twice as wide as it is shown.
        #expect(page.picture.image?.size == NSSize(width: 880, height: 556))
        #expect(page.picture.frame == page.bounds && page.bounds.size == ChatGlance.page)
        let gone = PagePreview(off, size: ChatGlance.page, ground: .black)
        #expect(try await waitFor(20) { gone.state == .failed })
    }
}
