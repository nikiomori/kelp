import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// What is typed goes to an agent, so the keys are where you look: a tab that goes gives them back to where you were, and
// what comes by itself leaves them with whoever types.

/// A text that counts how often it lost the keys: they may come back in the same turn, but not a word half typed.
private final class CountedText: NSTextView {
    private(set) var losses = 0
    override func resignFirstResponder() -> Bool {
        losses += 1
        return super.resignFirstResponder()
    }
}

/// A tab to type in: its text, and a field to find words in it.
@MainActor private final class Typed: TabContent {
    let uri: String, view = NSView(), text = CountedText(), find = CountedText()
    var title: String { uri }
    var icon: NSImage? { nil }
    init(_ uri: String) {
        self.uri = uri
        view.addSubview(text)
        view.addSubview(find)
    }
    func focus() { text.window?.makeFirstResponder(text) }
    func goTo(line: Int, focus: Bool) { if focus { self.focus() } }
    func close() async -> Bool { true }
}

/// An editor area in a window (unseen, as every test's is), with its panes side by side as the user left them. Each of
/// `panes` is a row of tabs, the first one in front. Beside them is a list, as the one of the files.
@MainActor private final class Desk {
    let app: AppModel, area: EditorArea, window: NSWindow, list = NSTextView()
    init(_ panes: String...) async throws {
        _ = testHome
        let tabs = Builtin("test.typed", "Typed", "", icon: "doc") { _ in
            Contributions(tabs: [TabProvider(schemes: ["session", "page", "file"]) { Typed($0) }])
        }
        app = AppModel(builtins: [tabs])
        app.extensions.reload()
        var layout = WorkspaceLayout()
        for pane in panes {
            let gid = layout.newGroup(beside: layout.root?.sessions.last, vertical: true)
            for uri in pane.split(separator: " ") { layout.add(String(uri), to: gid, select: false) }
        }
        layout.manual = true
        app.workbench.layouts["w"] = layout
        app.sessions = layout.allTabs.filter { TabURI.scheme($0.uri) == "session" }.map {
            Self.chat(TabURI.body($0.uri))
        }
        area = EditorArea(app: app, workspaceId: "w")
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(list)
        window.contentView?.pin(area.view)
        window.orderFrontRegardless()
        area.render()
        #expect(try await waitFor { self.area.contents.count == panes.count })   // built one per run-loop turn
    }
    static func chat(_ id: String) -> Session {
        Session(id: id, worktreeId: "w", cwd: "/tmp", command: "claude", agent: "claude")
    }
    func done() { window.orderOut(nil) }
    func tab(_ uri: String) throws -> String { try #require(area.layout.tab(uri: uri)?.id) }
    func typed(_ uri: String) throws -> Typed { try #require(area.contents[try tab(uri)] as? Typed) }
    /// The tab that has the keys.
    var keys: String? {
        area.contents.values.first { ($0 as? Typed)?.text === window.firstResponder }?.uri
    }
}

/// A page closed gives the keys back to the chat it was opened from, not to the first of all. So does one that ends by
/// itself.
@MainActor @Test(arguments: ["session:a", "session:b", "session:c"], [true, false])
func aClosedPageGivesTheKeysBackToTheChatItWasOpenedFrom(chat: String, byHand: Bool) async throws {
    let desk = try await Desk("session:a", "session:b", "session:c")
    defer { desk.done() }
    desk.window.makeFirstResponder(try desk.typed(chat).text)   // as a click there does
    desk.area.open("page:x", split: .right)
    #expect(try await waitFor { desk.keys == "page:x" })
    let page = try desk.tab("page:x")
    if byHand { desk.area.closeTab(page) } else { desk.area.drop(page) }
    #expect(try await waitFor { desk.keys == chat })
    #expect(desk.area.layout.focusedGroup?.selectedTab?.uri == chat)
}

/// While one pane fills the area, a tab closed in it leaves the keys there: where you were before is out of sight.
@MainActor @Test func aZoomedPaneKeepsTheKeys() async throws {
    let desk = try await Desk("session:a", "session:b page:x")
    defer { desk.done() }
    desk.window.makeFirstResponder(try desk.typed("session:a").text)
    desk.area.select(try desk.tab("page:x"))
    let pane = desk.area.layout.focused
    desk.area.zoomed = pane
    desk.area.redraw()
    desk.area.drop(try desk.tab("page:x"))
    #expect(desk.area.zoomed == pane && desk.area.layout.focused == pane)
    #expect(try await waitFor { desk.keys == "session:b" })
}

/// ⌘W closes the tab in front from a list beside it too, and the keys are the chat's then. A tab that ends by itself
/// leaves them in the list.
@MainActor @Test(arguments: [true, false]) func aTabClosedFromAListBringsTheKeys(byHand: Bool) async throws {
    let desk = try await Desk("session:a", "page:x session:b")
    defer { desk.done() }
    desk.area.select(try desk.tab("page:x"))
    #expect(try await waitFor { desk.keys == "page:x" })
    desk.window.makeFirstResponder(desk.list)
    if byHand { desk.area.closeFocusedTab() } else { desk.area.drop(try desk.tab("page:x")) }
    #expect(try await waitFor { desk.area.layout.tab(uri: "page:x") == nil })
    if byHand { #expect(try await waitFor { desk.keys != nil }) } else { await mainQueueTurns() }
    #expect((desk.window.firstResponder === desk.list) == !byHand)
}

/// What changes the panes with nobody asking for it.
private enum Change: CaseIterable {
    case aTabEnds, oneOpensAside, aFileShowsAnotherLine, oneOpensBeside, aChatIsGone, aChatCame

    @MainActor func happen(on desk: Desk) throws {
        switch self {
        case .aTabEnds: desk.area.drop(try desk.tab("page:x"))
        case .oneOpensAside: desk.area.showAside("page:new", split: .right)
        case .aFileShowsAnotherLine: desk.area.showAside(TabURI.file("/tmp/kelp-none/a.txt", line: 7))
        case .oneOpensBeside: desk.area.showBeside("page:new", of: "session:a", replacing: nil)
        case .aChatIsGone:
            desk.app.sessions.removeAll { $0.id == "a" }
            desk.area.reconcile()
        case .aChatCame:
            desk.app.sessions.append(Desk.chat("d"))
            desk.area.reconcile()
        }
    }
}

/// None of it takes the keys from who types, in the tab or in its field to find words: the caret stays, and a word half
/// typed in another script stays half typed.
@MainActor @Test(arguments: Change.allCases, [true, false])
private func whatComesByItselfLeavesTheKeysAlone(_ change: Change, finding: Bool) async throws {
    let desk = try await Desk("session:a", "session:b page:y", "page:x", TabURI.file("/tmp/kelp-none/a.txt"))
    defer { desk.done() }
    let tab = try desk.typed("session:b"), text = finding ? tab.find : tab.text
    desk.window.makeFirstResponder(text)
    text.string = "Look at the queue"
    text.setSelectedRange(NSRange(location: 4, length: 0))
    text.setMarkedText(
        "か", selectedRange: NSRange(location: 1, length: 0),
        replacementRange: NSRange(location: NSNotFound, length: 0))
    try change.happen(on: desk)
    let shown = desk.area.layout.root?.sessions.count
    #expect(try await waitFor { desk.area.groupViews.values.count { $0.window != nil } == shown })
    await mainQueueTurns()
    #expect(desk.window.firstResponder === text && text.losses == 0)
    #expect(text.hasMarkedText() && text.selectedRange().location == 5)
}

/// A file that an agent you follow changes opens beside that agent, not over the chat you type in: also when yours is
/// the only other pane, and when the file it showed last stands behind your chat.
@MainActor @Test(arguments: ["session:b", "session:b page:last"])
func aFollowedFileLeavesYourChatInSight(yours: String) async throws {
    let desk = try await Desk("session:a", yours)
    defer { desk.done() }
    let text = try desk.typed("session:b").text
    desk.window.makeFirstResponder(text)
    desk.area.showBeside("page:next", of: "session:a", replacing: "page:last")
    await mainQueueTurns()
    #expect(desk.window.firstResponder === text && text.losses == 0)
    #expect(desk.area.layout.tab(uri: "page:next") != nil && desk.area.layout.tab(uri: "page:last") == nil)
    #expect(desk.area.layout.groups.count == (yours == "session:b" ? 3 : 2))
}

/// A group whose only chat left shows its start page however often it is drawn, under the name the group has by then.
/// The page comes by itself too, and leaves the keys to who types.
@MainActor @Test func anEmptiedGroupShowsItsStartPage() async throws {
    let desk = try await Desk("session:a")
    defer { desk.done() }
    desk.app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: "/tmp", note: "Fix the queue")]
    desk.window.makeFirstResponder(desk.list)
    desk.area.drop(try desk.tab("session:a"))
    desk.area.render()
    let page = try #require(desk.area.view.subviews.first as? StartView)
    #expect(desk.area.view.subviews == [page])
    func says(_ name: String) -> Bool { page.allSubviews(of: NSTextField.self).contains { $0.stringValue == name } }
    #expect(says("Fix the queue"))
    desk.app.worktrees[0].note = "Workspace 2"
    #expect(try await waitFor { says(desk.app.worktrees[0].displayName) } && !says("Fix the queue"))
    await mainQueueTurns()
    #expect(desk.window.firstResponder === desk.list)
}

/// At a web page nobody in the panes has the keys, and a chat that comes or ends then takes none: what is typed is the
/// page's.
@MainActor @Test(arguments: Change.allCases)
private func whatComesByItselfTakesNoKeysFromAPage(_ change: Change) async throws {
    let desk = try await Desk("session:a", "session:b page:y", "page:x", TabURI.file("/tmp/kelp-none/a.txt"))
    defer { desk.done() }
    desk.app.workbench.webHasKeys = true
    desk.window.makeFirstResponder(nil)
    try change.happen(on: desk)
    await mainQueueTurns()
    #expect(desk.window.keysAreFree)
}

/// Until what was put on the main queue before now has run, and what that put there.
@MainActor private func mainQueueTurns() async {
    for _ in 0..<8 { await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } } }
}

/// Keys asked for before something could take them are its own once it can, unless somebody else got them meanwhile.
@MainActor
@Test(
    arguments: [("a", "a", true), ("a", "b", false), ("a", nil, true), (nil, "b", false), (nil, nil, true)]
        as [(String?, String?, Bool)])
func lateKeysComeOnlyWhereNobodyElseTypes(had: String?, has: String?, comes: Bool) {
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
    let texts = ["a": NSTextView(), "b": NSTextView()]
    texts.values.forEach { window.contentView?.addSubview($0) }
    var late = LateKeys()
    func come() -> Bool { late.come(in: window) }   // #expect calls nothing that changes a value
    #expect(!come())   // nobody asked
    window.makeFirstResponder(had.flatMap { texts[$0] })
    late.ask(in: window)
    window.makeFirstResponder(has.flatMap { texts[$0] })
    #expect(come() == comes)
    #expect(!come())   // once
    late.ask(in: nil)   // before it was in a window, which says nothing of who has them
    #expect(come())
}

/// A chat in its pane and another field beside it, in a window that is never shown.
@MainActor private func chatBesideAField(_ status: AgentStatus) -> (AppModel, PaneView, NSTextView, NSWindow) {
    let app = BareApp().app, other = NSTextView()
    let chat = Session(id: "a", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: status)
    app.sessions = [chat]
    let pane = PaneView(session: chat, app: app), window = halves(pane, 500)
    (window.contentView as? NSSplitView)?.arrangedSubviews[1].addSubview(other)
    pane.showChat(true)
    return (app, pane, other, window)
}
@MainActor private func field(of pane: PaneView) -> StartPrompt? {
    pane.layoutSubtreeIfNeeded()
    return pane.allSubviews(of: StartPrompt.self).first
}
@MainActor private func hasKeys(_ view: NSView?) -> Bool {
    view.map { (view?.window?.firstResponder as? NSView)?.isDescendant(of: $0) == true } == true
}

/// A chat that turns to its terminal by itself takes the keys along only when it has them. Its button brings them.
@MainActor @Test(arguments: [(false, false, false), (false, true, true), (true, false, true)])
func aChatTurnsToItsTerminalWithItsOwnKeysOnly(byHand: Bool, hadThem: Bool, gets: Bool) async throws {
    let (_, pane, other, window) = chatBesideAField(.idle)
    #expect(try await waitFor(5) { field(of: pane)?.window != nil })
    if hadThem { pane.focus() } else { window.makeFirstResponder(other) }
    #expect(hasKeys(field(of: pane)) == hadThem)
    pane.chat?.model.showTerminal(byHand)
    #expect(pane.chat == nil && pane.ghostty != nil)
    #expect(hasKeys(pane.ghostty) == gets && hasKeys(other) == !gets)
}

/// A field that comes on screen once its agent runs again takes the keys it was asked to, unless they went on to
/// another pane by then.
@MainActor @Test(arguments: [true, false]) func aFieldThatComesLateLeavesTheKeysToWhoTypes(elsewhere: Bool) async throws
{
    let (app, pane, other, window) = chatBesideAField(.exited)
    #expect(field(of: pane) == nil)
    pane.focus()
    if elsewhere { window.makeFirstResponder(other) }
    app.sessions[0].status = .idle
    #expect(try await waitFor(5) { field(of: pane)?.window != nil })
    #expect(hasKeys(field(of: pane)) == !elsewhere && hasKeys(other) == elsewhere)
}

/// An ended chat has no field and takes the keys itself, so ⌘W closes it after a click in it, not the tab beside it.
@MainActor @Test func anEndedChatTakesTheKeysItself() async throws {
    let (_, pane, other, window) = chatBesideAField(.exited), chat = try #require(pane.chat?.view)
    window.makeFirstResponder(other)
    pane.focus()
    #expect(window.firstResponder === chat)

    window.makeFirstResponder(other)
    pane.endedBar.mouseDown(with: Hand(window: window).event(.leftMouseDown, .zero))
    #expect(window.firstResponder === chat, "a click on its bar")
}

/// A message that a stopped agent gave back lands in its field. Who went on to another chat meanwhile goes on there.
@MainActor @Test(arguments: [true, false]) func aMessageGivenBackLeavesTheKeysToWhoTypes(elsewhere: Bool) async throws {
    let (_, pane, other, window) = chatBesideAField(.working)
    #expect(try await waitFor(5) { field(of: pane)?.window != nil })
    window.makeFirstResponder(elsewhere ? other : nil)
    let chat = try #require(pane.chat)
    chat.field.putBack(ChatDraft(sent: "Look at the queue"), chat.model)
    #expect(field(of: pane)?.value == "Look at the queue")
    #expect(hasKeys(field(of: pane)) == !elsewhere && hasKeys(other) == elsewhere)
}

/// So does a message that couldn't be sent, over what was typed since, whose caret stays in its place.
@MainActor @Test(arguments: ["", "And the tests"]) func aMessageNotTakenIsBackInTheField(typed: String) async throws {
    let (_, pane, _, _) = chatBesideAField(.idle), sent = "Look at the queue"   // no kelpd takes it
    #expect(try await waitFor(5) { field(of: pane)?.window != nil })
    let chat = try #require(pane.chat), field = try #require(field(of: pane))
    chat.field.focus()
    field.type(sent)
    chat.field.send()
    #expect(field.value.isEmpty)
    field.type(typed)
    let caret = NSRange(location: typed.isEmpty ? 0 : 3, length: 0)
    field.allSubviews(of: NSTextView.self).first?.setSelectedRange(caret)
    #expect(try await waitFor(5) { field.value == (typed.isEmpty ? sent : sent + "\n" + typed) })
    #expect(field.caret == (typed.isEmpty ? sent : sent + "\nAnd").utf16.count)
    #expect(chat.model.draft.text == field.value)
}
