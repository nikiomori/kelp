import AppKit
import Core
import Foundation
import SwiftUI
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// An agent's terminal offers Send Selection to Agent, with its key, as a shell's does, so one agent's error goes to
/// another; with nothing selected there is no item and ⌥⌘↩ has nothing to send.
@MainActor @Test func anAgentsTerminalSendsItsSelectionToAnotherAgent() {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    for (id, agent) in [("a", "codex"), ("s", Session.shellAgent)] {
        let pane = PaneView(session: Session(id: id, cwd: "/", command: agent, agent: agent, status: .idle), app: app)
        let menu = NSMenu()
        pane.addSend(to: menu, selection: "error: call can throw")
        let send = menu.items.last
        #expect(send?.title == "Send Selection to Agent")
        #expect(
            send.map { KeyBindings.display(KeySpec(key: $0.keyEquivalent, mods: .init($0.keyEquivalentModifierMask))) }
                == "⌥⌘↩")
        let none = NSMenu()
        pane.addSend(to: none, selection: "")
        #expect(none.items.isEmpty)
        #expect(!pane.sendSelectionToAgent())
    }
}

/// What floats in a terminal's corner is made once there is something to float: SwiftUI worked each empty one out again
/// at every switch of workspace. It stays under a card that was there before it.
@MainActor @Test(.timeLimit(minutes: 1)) func aTerminalsCornerComesWithWhatItShows() async throws {
    _ = testHome
    let shown = CornerWords()
    let app = AppModel(builtins: [
        Builtin("test.corner", "Corner", "", icon: "doc") { _ in
            Contributions(chatCorner: { _, _ in shown.words.map { AnyView(Text(verbatim: $0)) } })
        }
    ])
    app.extensions.reload()
    let pane = PaneView(session: Session(id: "c", cwd: "/", command: "codex", agent: "codex", status: .idle), app: app)
    await mainActorTurns()
    #expect(pane.corner == nil)
    let card = NSView()
    pane.overlay(card)
    shown.words = "localhost:5173"
    #expect(try await waitFor { pane.corner != nil })
    let corner = try #require(pane.corner)
    #expect(corner.superview === pane && !corner.isHidden && card.superview === pane.foot)
    let stands = [pane.ghostty, corner, pane.foot]
    #expect(pane.subviews.filter { stands.contains($0) } == stands)
    shown.words = "localhost:5174"
    await mainActorTurns()
    #expect(pane.corner === corner)
    // As large as what it shows, at the pane's edge: the clicks beside it are the terminal's.
    pane.setFrameSize(NSSize(width: 800, height: 600))
    pane.layoutSubtreeIfNeeded()
    #expect(corner.frame.maxX == 800 && (50..<200).contains(corner.frame.width) && corner.frame.height < 60)
}
@MainActor @Observable private final class CornerWords { var words: String? }

/// In an agent's own pane a selection can be quoted back to it: Quote in Reply comes before Send Selection to Agent,
/// with no key of its own, and ⌘P has it while that agent is in front with text selected. A shell's pane has none.
@MainActor
@Test(arguments: [
    ("codex", ["Quote in Reply", "Send Selection to Agent"]), (Session.shellAgent, ["Send Selection to Agent"])
])
func anAgentsPaneQuotesASelectionInReply(agent: String, titles: [String]) {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let s = Session(id: "q-" + agent, cwd: "/", command: agent, agent: agent, status: .idle)
    app.upsert(s)
    let pane = PaneView(session: s, app: app), menu = NSMenu()
    pane.addSend(to: menu, selection: "/settings still lands on /home")
    #expect(menu.items.map(\.title) == titles)
    #expect(menu.items.first { $0.title == "Quote in Reply" }?.keyEquivalent ?? "" == "")
    #expect(app.extensions.command("terminal.quoteInReply")?.key == nil)
    #expect(app.extensions.command("terminal.quoteInReply")?.enabled?() == false)   // no agent in front
    #expect(!pane.quoteInReply())   // nothing selected
}

/// Quote in Reply puts "> " before each line of the selection, and a new line after it for the answer.
@Test(arguments: [
    ("its guard runs first.", "> its guard runs first.\n"),
    ("one\ntwo\n", "> one\n> two\n"),
    ("one\n\nthree", "> one\n> \n> three\n")
])
func quoteInReplyQuotesEachLine(selection: String, typed: String) {
    #expect(PaneView.quoted(selection) == typed)
}

/// A terminal out of sight lets go of its surface after a while, Pause idle agents off or not (only sooner when it's
/// on); it isn't "Session ended" meanwhile, and shown again it attaches anew. All in one main-actor turn: the attach's
/// own exit (no `kelp` beside the test runner) can't come in between.
@MainActor @Test func aHiddenTerminalLetsGoOfItsSurfaceWithoutLookingStopped() throws {
    _ = testHome
    #expect(PaneView.offScreenWait(hibernateMinutes: 0) == PaneView.releaseAfter)
    #expect(PaneView.offScreenWait(hibernateMinutes: 1) == min(60, PaneView.releaseAfter))
    let app = AppModel(builtins: Builtins.tested)
    let s = Session(id: "s1", cwd: "/", command: "claude", agent: "claude", status: .idle)
    app.upsert(s)
    app.connected = true
    let pane = PaneView(session: s, app: app)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView?.addSubview(pane)
    pane.removeFromSuperview()
    #expect(pane.offScreen != nil)   // timed with the setting at its default (0, off)
    pane.offScreen?.cancel()
    pane.letGo()
    #expect(pane.ghostty == nil && pane.released)
    pane.update(s)   // a status change while it's hidden
    #expect(pane.endedHeight.constant == 0)
    window.contentView?.addSubview(pane)
    #expect(pane.ghostty != nil && !pane.released && pane.offScreen == nil)
    #expect(pane.endedHeight.constant == 0)
}

/// An agent started again under its id gets a terminal of its own: at once on screen, and when it's shown again if it's
/// hidden. A paused one woke for the terminal that is there. All in one main-actor turn, as above.
@MainActor @Test func aTerminalFollowsItsAgentOpenedAgain() throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    var s = Session(id: "s4", cwd: "/", command: "codex", agent: "codex", status: .done, pid: 1)
    app.upsert(s)
    app.connected = true
    let pane = PaneView(session: s, app: app)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    func hear(_ status: AgentStatus, _ pid: Int32) {
        (s.status, s.pid) = (status, pid)
        app.upsert(s)
        pane.update(s)
    }
    window.contentView?.addSubview(pane)
    let first = try #require(pane.ghostty)
    hear(.working, 1)
    hear(.done, 1)
    #expect(pane.ghostty === first)
    hear(.done, 2)
    #expect(pane.ghostty != nil && pane.ghostty !== first && pane.attached)

    pane.removeFromSuperview()
    pane.offScreen?.cancel()
    hear(.done, 3)
    #expect(pane.ghostty == nil && pane.released && pane.endedHeight.constant == 0)
    window.contentView?.addSubview(pane)
    #expect(pane.ghostty != nil && pane.attached)

    pane.removeFromSuperview()
    pane.offScreen?.cancel()
    hear(.paused, 3)
    window.contentView?.addSubview(pane)
    let woken = try #require(pane.ghostty)
    hear(.idle, 4)
    #expect(pane.ghostty === woken)
}

/// A terminal let go of while hidden, whose session ended meanwhile, shows its last screen when shown again: its log
/// printed back above the ended bar, not an empty area.
@MainActor @Test func anEndedPaneShownAgainShowsItsLastScreen() throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    let s = Session(id: "s3", cwd: "/", command: "make test", agent: Session.shellAgent, status: .idle)
    app.upsert(s)
    app.connected = true
    let pane = PaneView(session: s, app: app)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView?.addSubview(pane)
    pane.removeFromSuperview()
    pane.offScreen?.cancel()
    pane.letGo()
    #expect(pane.ghostty == nil)
    var ended = s
    ended.status = .exited
    ended.exitCode = 2
    app.upsert(ended)
    pane.update(ended)   // it ends while hidden
    window.contentView?.addSubview(pane)
    #expect(pane.ghostty != nil && !pane.released)
    #expect(pane.endedHeight.constant > 0)
}

/// A file dragged over an agent's pane shows where it will land, as over an editor pane: the drop hint across the pane,
/// made only once something is dragged there. It goes when the drag leaves.
@MainActor @Test func aDragOverAnAgentsPaneShowsWhereItLands() async throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    let s = Session(id: "s2", cwd: "/", command: "claude", agent: "claude", status: .idle)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    pane.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
    #expect(!pane.subviews.contains { $0 is DropHint })
    let drag = Drag()
    #expect(pane.draggingEntered(drag) == .copy)
    let hint = try #require(pane.subviews.last as? DropHint)
    #expect(!hint.isHidden && hint.frame == DropHint.across(pane.bounds))
    pane.draggingExited(drag)
    try await waitFor { hint.isHidden }
}

/// A drag in progress, as AppKit hands one to a view it is over.
private final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}

/// The words a right-click lands on: a web address is a link (without the full stop after it), a file:// one or a word
/// isn't.
@Test(arguments: [
    ("http://localhost:5173/", "http://localhost:5173/"),
    ("https://github.com/nikiomori/kelp.", "https://github.com/nikiomori/kelp"),
    ("file:///tmp/x.txt", nil),
    ("src/auth/callback.ts", nil),
    ("TODO:", nil)
])
func aWordIsALinkWhenItsAWebAddress(word: String, link: String?) {
    #expect(PaneView.link(word)?.absoluteString == link)
}

/// Right-click on a link offers Open Link and Copy Link, on a file Open, Quick Look, Reveal in Finder and Copy Path,
/// above the menu's own items; elsewhere nothing is added.
@MainActor @Test func aRightClickOnALinkOrAPathOffersIt() throws {
    _ = testHome
    let dir = tmp()
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("src"), withIntermediateDirectories: true)
    try "".write(to: dir.appendingPathComponent("src/session.ts"), atomically: true, encoding: .utf8)
    let app = AppModel(builtins: Builtins.tested)
    let s = Session(id: "t1", cwd: dir.path, command: "zsh", agent: Session.shellAgent, status: .idle)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    for (words, titles) in [
        (["http://localhost:5173/"], ["Open Link", "Copy Link", ""]),
        (["src/session.ts:12", "session.ts:12"], ["Open", "Quick Look", "Reveal in Finder", "Copy Path", ""]),
        (["redirect"], [])
    ] {
        let menu = NSMenu()
        pane.addLinkItems(to: menu, words: words)
        #expect(menu.items.map(\.title) == titles)
    }
}

/// The snapshots' right click (KELP_MENU) gets a terminal's menu as a real right click does: the terminal's own view
/// has none, so the click goes up to its pane's.
@MainActor @Test func theRightClickKnobOnATerminalGetsItsPanesMenu() throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    let s = Session(id: "knob", cwd: "/", command: "zsh", agent: Session.shellAgent, status: .idle)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    window.contentView?.addSubview(pane)
    defer { pane.removeFromSuperview() }
    let terminal = try #require(pane.ghostty)
    let click = try #require(
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    #expect(terminal.menu(for: click) == nil)
    let titles = terminal.rightClickMenu(for: click)?.items.map(\.title)
    #expect(titles?.contains("Paste") == true && titles == pane.menu(for: click)?.items.map(\.title))
}

/// Quick Look shows the file a path names, from the right-click menu, which shows ⌘Y (the key for the path under the
/// pointer, no other command's), in an agent's pane as in a shell's; a word isn't a file. A remote project's path is
/// taken too, to be copied from its host first. No session in front: ⌘Y is off.
@MainActor @Test func quickLookShowsTheFileAPathNames() throws {
    _ = testHome
    _ = NSApplication.shared   // the host's banner: there is no daemon here
    let dir = tmp()
    try "%PDF".write(to: dir.appendingPathComponent("report.pdf"), atomically: true, encoding: .utf8)
    let remote = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: remote) }
    try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
        .write(to: remote.appendingPathComponent(RemoteHost.marker))
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    #expect(app.extensions.command("terminal.quickLook")?.enabled?() == false)
    #expect(app.extensions.all.commands.filter { $0.key == "cmd+y" }.map(\.id) == ["terminal.quickLook"])
    for agent in [Session.shellAgent, "claude"] {
        let s = Session(id: "ql-" + agent, cwd: dir.path, command: agent, agent: agent, status: .idle)
        app.upsert(s)
        let pane = PaneView(session: s, app: app), menu = NSMenu()
        pane.addLinkItems(to: menu, words: ["report.pdf"])
        let look = try #require(menu.items.first { $0.title == "Quick Look" })
        #expect(
            KeyBindings.display(KeySpec(key: look.keyEquivalent, mods: .init(look.keyEquivalentModifierMask))) == "⌘Y")
        var shown: [String] = []
        #expect(pane.quickLook(["report.pdf"]) { shown.append($0.lastPathComponent) })
        #expect(!pane.quickLook(["redirect"]) { shown.append($0.lastPathComponent) })
        #expect(shown == ["report.pdf"])
    }
    let onHost = Session(id: "ql-host", worktreeId: "w", cwd: remote.path, command: "zsh", agent: Session.shellAgent)
    app.upsert(onHost)
    let pane = PaneView(session: onHost, app: app)
    #expect(pane.quickLook(["/tmp/test-results/x.png"]) { _ in })
    #expect(!pane.quickLook(["redirect"]) { _ in })
}

/// ⌘Y lists the files the pane shows, the lowest (newest) first, each once, and starts at the one under the pointer,
/// else at the first; a web link or a word isn't one. A file under the pointer that isn't read off the screen whole (a
/// path broken across rows) comes first.
@Test(arguments: [
    ([], ["report.pdf", "index.html", "demo.mp4"], 0),
    (["out/index.html"], ["report.pdf", "index.html", "demo.mp4"], 1),
    (["redirect"], ["report.pdf", "index.html", "demo.mp4"], 0),
    (["out/notes.md"], ["notes.md", "report.pdf", "index.html", "demo.mp4"], 0)
])
func quickLookListsTheFilesOnScreen(under: [String], files: [String], start: Int) throws {
    let dir = tmp()
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("out"), withIntermediateDirectories: true)
    for name in ["demo.mp4", "index.html", "report.pdf", "notes.md"] {
        try "x".write(to: dir.appendingPathComponent("out/" + name), atomically: true, encoding: .utf8)
    }
    let screen = """
        ⏺ Done. Three files are ready (see https://example.com/x.html):
          out/demo.mp4
          out/index.html, then out/demo.mp4 again
          out/report.pdf.
        > \u{20}
        """
    let shown = PaneView.filesShown(screen, under: under, cwd: dir.path, elsewhere: [])
    #expect(shown.files.map { ($0 as NSString).lastPathComponent } == files)
    #expect(shown.start == start)
    #expect(PaneView.filesShown("nothing here", under: [], cwd: dir.path, elsewhere: []).files.isEmpty)
}

/// Quick Look's list of files hands the panel each of them, ← and → stepping through; one file is a list of one.
@MainActor @Test func quickLookTakesSeveralFiles() {
    let files = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.pdf")]
    let many = QuickLookList(urls: { files }), one = QuickLookList(url: { files[1] }),
        none = QuickLookList(url: { nil })
    #expect(many.numberOfPreviewItems(in: nil) == 2)
    #expect(many.previewPanel(nil, previewItemAt: 1) as? URL == files[1])
    #expect(one.numberOfPreviewItems(in: nil) == 1 && one.previewPanel(nil, previewItemAt: 0) as? URL == files[1])
    #expect(none.numberOfPreviewItems(in: nil) == 0)
    let awaited = QuickLookList(urls: { [files[0], nil] })
    #expect(awaited.numberOfPreviewItems(in: nil) == 2)
    #expect(awaited.previewPanel(nil, previewItemAt: 1).map { $0.previewItemURL == nil } == true)
}

/// Space in Quick Look's panel closes it, as in the Finder; other keys go to the panel.
@MainActor @Test(arguments: [(" ", true, true), ("a", true, false), (" ", false, false)])
func spaceClosesQuickLook(key: String, down: Bool, closes: Bool) throws {
    let event = try #require(
        NSEvent.keyEvent(
            with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
            keyCode: key == " " ? 49 : 0))
    #expect(PathQuickLook.closes(event) == closes)
}

/// Reset Terminal follows Clear in a terminal's right-click menu; an agent's has neither. With no terminal in front, the
/// palette's Reset Terminal is off.
@MainActor @Test func aTerminalsMenuCanResetIt() throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    #expect(app.extensions.command("terminal.reset")?.enabled?() == false)
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    for (agent, middle) in [(Session.shellAgent, ["Find…", "Clear", "Reset Terminal"]), ("claude", ["Find…"])] {
        let s = Session(id: agent, cwd: "/", command: agent, agent: agent, status: .idle)
        app.upsert(s)
        let pane = PaneView(session: s, app: app)
        window.contentView?.addSubview(pane)
        defer { pane.removeFromSuperview() }
        let click = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let titles = pane.menu(for: click)?.items.map(\.title)
        #expect(
            titles
                == ["Copy", "Paste", "Select All", ""] + middle + [
                    "", "New Terminal to the Right", "New Terminal Below"
                ])
    }
}
