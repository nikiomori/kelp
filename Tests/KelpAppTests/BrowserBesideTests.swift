import AppKit
import Core
import DesignKit
import EditorKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import KelpApp
@testable import KelpKit

// What stands beside a page in the browser: a chat or a note of the tab's own, and the bar over the page.

/// The browser in a window never put on screen, with two empty tabs (the second in front) and two chats.
@MainActor private func browser() throws -> (AppModel, MainWindowController, BrowserPlace, [String]) {
    _ = testHome
    let app = AppModel(builtins: Builtins.all)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
    app.worktrees = [Worktree(id: "a", repoId: "r1", branch: "a", path: "/tmp/atlas/a")]
    app.sessions = ["s1", "s2"].map { Session(id: $0, worktreeId: "a", cwd: "/", command: "claude", agent: "claude") }
    app.workbench.show(workspace: "a")
    app.workbench.switchPlace()
    let place = try #require(app.workbench.place as? BrowserPlace)
    place.restore()
    let first = place.tabs.front
    place.open(PlaceTabs.blank)
    return (app, main, place, [first, place.tabs.front].compactMap { $0 })
}

@MainActor @Test func aChatStandsBesideItsOwnTab() async throws {
    let (app, main, place, ids) = try browser()
    defer { main.window?.orderOut(nil) }
    place.side.layoutSubtreeIfNeeded()
    var edge: CGFloat { place.side.bounds.maxX - Metrics.gapWide }   // the window's own size may change meanwhile
    #expect(place.chat == nil && place.beside.card.isHidden && place.pane.frame.maxX == edge)

    place.show(beside: TabURI.session("s1"))
    place.side.layoutSubtreeIfNeeded()
    let panel = try #require(place.beside.panel)
    #expect(place.chat == "s1" && !place.beside.card.isHidden)
    #expect(place.pane.frame.maxX < place.beside.card.frame.minX && place.beside.card.frame.maxX == edge)
    #expect(app.workbench.shows(session: "s1"))   // so no notification says what the user sees
    #expect(!app.workbench.shows(session: "s2"))

    place.tabs.front = ids[0]
    #expect(try await waitFor { place.chat == nil })
    place.side.layoutSubtreeIfNeeded()
    #expect(place.pane.frame.maxX == edge)
    #expect(!app.workbench.shows(session: "s1"))
    place.tabs.front = ids[1]
    #expect(try await waitFor { place.beside.panel === panel })   // as it was left

    app.workbench.replace(session: "s1", with: "s2", workspace: "a")   // it started over
    #expect(try await waitFor { place.chat == "s2" })
    app.workbench.closeTab(uri: TabURI.session("s2"))
    #expect(try await waitFor { place.chat == nil })

    place.show(beside: TabURI.session("s1"))
    app.sessions = []
    #expect(try await waitFor { place.beside.panel == nil })
}

@MainActor @Test func aQuestionsChatComesBesideThePageItWasAskedOn() throws {
    let (_, main, place, ids) = try browser()
    defer { main.window?.orderOut(nil) }
    place.told("Sent", "s1", on: ids[0])   // the user went on to the other tab meanwhile
    #expect(place.tabs[ids[0]]?.beside == TabURI.session("s1") && place.chat == nil && place.tabs.front == ids[1])
    place.told("Sent", "s2", on: ids[1])
    #expect(place.chat == "s2")
    place.told("Sent", "s1", on: "closed")
    #expect(place.chat == "s2")
}

/// The chat beside the page is asked on, unless the words would land in its own question.
@MainActor @Test func aQuestionGoesToTheChatBesideThePage() throws {
    let (app, main, _, _) = try browser()
    defer { main.window?.orderOut(nil) }
    #expect(AskChoices(app).first?.id == "new:r1")
    #expect(AskChoices(app, beside: "s1").first?.id == "chat:s1")
    app.sessions[0].status = .waiting
    #expect(AskChoices(app, beside: "s1").first?.id == "new:r1")
}

/// ⌘W closes what the user types in: the panel, and then the tab.
@MainActor @Test func closingTakesThePanelTheUserIsIn() async throws {
    let (_, main, place, ids) = try browser()
    defer { main.window?.orderOut(nil) }
    place.show(beside: TabURI.session("s1"))
    let field = NSTextView()
    place.beside.card.addSubview(field)
    main.window?.makeFirstResponder(field)
    #expect(place.beside.hasFocus && place.front === place.beside.panel?.content)
    place.run("editor.closeTab")
    #expect(try await waitFor { place.beside.panel == nil })
    #expect(Set(place.tabs.pages.map(\.id)) == Set(ids))
    main.window?.makeFirstResponder(nil)
    #expect(place.front is BrowserTab)
    place.run("editor.closeTab")
    #expect(try await waitFor { place.tabs.pages.map(\.id) == [ids[0]] })
}

@MainActor @Test func aPageBesideAnotherIsClosedFromItsOwnBar() async throws {
    let (_, main, place, ids) = try browser()
    defer { main.window?.orderOut(nil) }
    place.tabs.pages[1].address = "https://atlas.example"
    place.openBeside()
    let new = try #require(place.tabs.front)
    #expect(place.tabs.split(ids[1]) == .init(left: ids[1], right: new))
    #expect(place.pages.pages.count == 2 && place.pages.pages.allSatisfy { !$0.placeBar.close.isHidden })
    place.closeHalf(try #require(place.live[new]))
    #expect(try await waitFor { place.tabs[new] == nil })   // it was empty
    #expect(place.tabs.front == ids[1])
    #expect(try await waitFor { place.pages.pages.map(\.placeBar.close.isHidden) == [true] })
}

@Test func twoPagesSideBySideHaveOnePanel() {
    var tabs = PlaceTabs()
    tabs.pages = ["a", "b", "c"].map { .init(id: $0, address: "https://\($0).example") }
    tabs.split("a", with: "b")
    for (uri, id) in [("session:1", "a"), ("session:2", "b"), ("session:3", "c")] { tabs.set(beside: uri, on: id) }
    #expect(tabs.pages.map(\.beside) == [nil, "session:2", "session:3"])
}

@Test(arguments: [
    ("Whale - Wikipedia", "Whale - Wikipedia.md"),
    ("  a/b:\n c\\d. ", "a-b- c-d.md"),
    ("..", "Note.md"),   // never a hidden file, nor out of the folder
    ("", "Note.md")
])
func aNoteIsNamedAfterItsPage(title: String, file: String) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("notes-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(PlaceNotes.recent(in: folder).isEmpty)
    let first = try PlaceNotes.make(about: title, "https://a.example/x", in: folder)
    let second = try PlaceNotes.make(about: title, "", in: folder)
    #expect(URL(fileURLWithPath: first).lastPathComponent == file)
    #expect(second == first.replacingOccurrences(of: ".md", with: " 2.md"))   // the first is never written over
    #expect(try String(contentsOfFile: first, encoding: .utf8).hasSuffix("\n\n<https://a.example/x>\n\n"))
    try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(60)], ofItemAtPath: first)
    let recent = PlaceNotes.recent(1, in: folder)
    #expect(recent.map(\.name) == [String(file.dropLast(3))])
}

/// There is no Save to think of in a note, whatever Auto Save is set to.
@MainActor @Test func aNoteSavesItself() {
    _ = testHome
    let app = AppModel(builtins: Builtins.all)
    let note = URL(fileURLWithPath: Paths.notes.path + "/Whale.md")
    #expect(FileTab(uri: TabURI.file(note.path), app: app).autosave)
    let text = MarkdownTab(editor: CodeEditor(text: "# Whale", url: note), url: note, app: app)
    _ = text.view
    #expect(text.currentMode == "edit")   // while other Markdown opens as Settings say: read, unless changed
    #expect(!FileTab(uri: TabURI.file("/tmp/atlas/Whale.md"), app: app).autosave)
}

/// Quitting right after typing waits for the note, as for any unsaved file.
@MainActor @Test func aNoteIsAmongTheUnsavedFiles() throws {
    let (app, main, place, _) = try browser()
    defer { main.window?.orderOut(nil) }
    place.show(beside: TabURI.file(Paths.notes.path + "/Whale.md"))
    let note = try #require(place.beside.panel?.content as? FileTab)
    #expect(app.workbench.editedFiles.isEmpty)
    note.isEdited = true
    #expect(app.workbench.editedFiles.map(\.uri) == [note.uri])
    note.isEdited = false
}

@Test func anAgentIsToldWhereTheNoteIs() {
    #expect(BrowserPlace.words("Which sing?", note: nil) == "Which sing?")
    #expect(BrowserPlace.words("Which sing?", note: "/n/Whale.md").contains("notes on this page are in /n/Whale.md"))
}

@MainActor
@Test(arguments: [
    ("https://www.github.com/a/b", "Pull requests", "github.com  /  Pull requests"),
    ("https://atlas.example:8443/", nil, "atlas.example:8443"),
    ("http://atlas.example/a", "Maps", "http://atlas.example  /  Maps"),   // it isn't secure, and says so
    ("https://en.wikipedia.org/wiki/Whale", "Whale - Wikipedia", "en.wikipedia.org  /  Whale"),
    ("https://www.youtube.com/", "YouTube", "youtube.com"),   // nothing is said twice
    ("about:blank", nil, "")
])
func aPagesBarSaysItsSiteAndName(address: String, title: String?, words: String) {
    #expect(PlaceBar.words(address, title: title).string == words)
}

/// A page's script that focuses a field doesn't get the keyboard for it: not from the page in front, and not from the
/// address the user types. The page in front has it from Kelp.
@MainActor @Test func aPageDoesNotTakeTheKeyboardByItself() async throws {
    let (server, address) = try await serving { _ in http("<title>Loaded</title><input id=a autofocus>") }
    let (_, main, place, _) = try browser()
    defer {
        main.window?.orderOut(nil)
        server.cancel()
    }
    var tabs = PlaceTabs()
    tabs.pages = ["x", "y"].map { .init(id: $0, address: address + "/" + $0) }
    tabs.splits = [.init(left: "x", right: "y", share: 0.5)]
    tabs.front = "x"
    place.tabs = tabs
    #expect(
        try await waitFor(40) {
            place.pages.pages.count == 2 && place.pages.pages.allSatisfy { $0.web.title == "Loaded" }
        })
    let front = try #require(place.frontPage), other = try #require(place.pages.pages.last)
    func grab(_ page: BrowserTab) async throws {
        // Its answer comes after what WebKit did about the focus.
        #expect(
            try await page.web.evaluateJavaScript("a.blur(); a.focus(); document.activeElement.id") as? String == "a")
    }
    place.focus()
    try await grab(other)
    #expect(main.window?.firstResponder === front.web)
    front.focusAddress()
    try await grab(front)
    #expect((main.window?.firstResponder as? NSTextView)?.delegate === front.address)
    place.tabs.front = "y"
    #expect(try await waitFor { main.window?.firstResponder === other.web })
}
