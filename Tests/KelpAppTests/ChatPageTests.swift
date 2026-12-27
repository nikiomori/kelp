import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

// The chat view's page: what stands under an answer, what find goes to, the files an answer names, and the way back to
// the end.

private typealias Turn = SessionConversation.Turn
private func at(_ second: Double) -> Date { Date(timeIntervalSince1970: second) }
private func answer(_ id: String, _ text: String, _ began: Double, _ ended: Double) -> Turn {
    var turn = Turn(id: id, role: .agent, text: text, at: at(began))
    turn.ended = at(ended)
    return turn
}
private let talk = [
    Turn(id: "u1", role: .user, text: "Bump Info.plist", at: at(10)), answer("a1", "Looking.", 11, 12),
    Turn(id: "d1", role: .did, text: "Read 1 file", at: at(13)), answer("a2", "Done.\n\nSee `Info.plist`.", 20, 82),
    Turn(id: "u2", role: .user, text: "Thanks", at: at(100)), answer("a3", "Info.plist is at 2.", 101, 103)
]

/// The words being said show until the file has them, whole, cut to fit, or with more after them. A file that is
/// behind by several messages takes none of them off the page, and one it never gets goes with the next. A message that
/// begins as an earlier one did isn't that one.
@Test(
    arguments: [
        (["One.\nTwo.\n"], [], ["One.\nTwo."]), (["Two."], ["One."], ["Two."]),
        (["One.\nTwo.\n"], ["One.\nTwo."], []), (["One.\nTwo.\n"], ["One.\nTwo.\nThree, cut sh"], []),
        ([" \n"], [], []), ([], [], []),
        ([String(repeating: "a", count: 500) + " end."], ["…" + String(repeating: "a", count: 300) + " end."], []),
        (["One.", "Two.", "Three."], [], ["One.", "Two.", "Three."]), (["One.", "Two."], ["One."], ["Two."]),
        (["One.", "Two."], ["One.", "Two."], []), (["Lost", "One.", "Two."], ["One."], ["Two."]),
        (["Let me look.", "Then this.", "Let me"], ["Let me look."], ["Then this.", "Let me"]),
        (["Done.", "Done."], ["Done."], ["Done."]), (["One.", "Two."], ["One.\n\nTwo."], [])
    ] as [([String], [String], [String])])
@MainActor func whatIsBeingSaidShowsUntilTheFileHasIt(saying: [String], file: [String], shown: [String]) {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    var event = ConversationEvent(session: "a", version: "1", saying: saying.last)
    event.earlier = saying.dropLast()
    app.land(event)
    // The same words in an earlier answer are another's; those before a message sent amid the work are this one's.
    var amid = Turn(id: "m", role: .user, text: "Also this", at: at(6))
    amid.amid = true
    let before = [answer("a0", saying.last ?? "", 1, 2), Turn(id: "u", role: .user, text: "Go", at: at(3))]
    model.show(.init(turns: before + file.map { answer("a1", $0, 4, 5) } + [amid], more: false, known: true))
    #expect(model.saying == shown)
}

/// A file that grows faster than it is read calls each read off for the next: the read goes on, or nothing would show.
@Test @MainActor func aReadCalledOffIsLetFinish() async {
    let model = ChatModel(id: "a", app: BareApp().app)
    let reading = Task { await model.refresh() }
    reading.cancel()
    await reading.value
    #expect(model.loaded)
}

/// The actions stand under the words each answer ends with, not under what it said on the way.
@Test func eachAnswerEndsOnce() throws {
    let done = ChatAnswer.all(talk, working: false)
    #expect(done.keys.sorted() == ["a2", "a3"])
    #expect(done["a2"] == .init(ended: at(82), began: at(10), after: nil))
    #expect(done["a3"] == .init(ended: at(103), began: at(100), after: at(82), last: true))
    #expect(ChatAnswer.all(talk, working: true).keys.sorted() == ["a2"])   // the last is still being given
}

/// A turn's snapshot and its place to fork from are found by when they were made, never a neighbour's.
@Test(arguments: [(9.0, true), (82, true), (83, false), (100, false)])
func anAnswerHoldsWhatHappenedInItsTurn(second: Double, holds: Bool) throws {
    let answers = ChatAnswer.all(talk, working: false)
    #expect(try #require(answers["a2"]).holds(at(second)) == holds)
    #expect(try #require(answers["a3"]).holds(at(second)) == (second > 82 && second <= 103))
}

@Test(arguments: [
    ("info.PLIST", ["a3 0", "a2 1", "u1 0"]), ("thanks", ["u2 0"]), ("Read 1", []), ("", []), ("`", [])
])
func findGoesFromTheNewestBlockBack(needle: String, found: [String]) {
    #expect(ChatFound.spots(talk, needle).map { "\($0.turn) \($0.block)" } == found)
}

@Test func anAnswersPathsAreLinksToFilesThatAreThere() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-links-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = folder.appendingPathComponent("Sources")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try "x".write(to: sources.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
    let blocks = ChatMarkdown.blocks(
        "Fixed `Sources/App.swift:12` (Sources/App.swift), not Sources/Gone.swift. [Site](https://x.dev/a.b) e.g.")
    let text = try #require(blocks.first?.texts.first)
    let words = ChatWords.paths(text).map(\.word)
    #expect(words == ["Sources/App.swift:12", "Sources/App.swift", "Sources/Gone.swift", "e.g"])
    let files = ChatWords.files(Set(words), cwd: folder.path, elsewhere: [])
    let links = ChatWords.linked(text, files).runs.compactMap(\.link).filter(\.isFileURL)
    #expect(links.map(\.lastPathComponent) == ["App.swift", "App.swift"])
    #expect(links.map(\.fragment) == ["L12", "L"])
}

/// A picture an answer names is found from the chat's folder, and drawn again once an agent has made it anew.
@MainActor @Test func aPictureInAnAnswerIsTheOneInItsFile() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kelp-answer-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("a b.png")
    func draw(_ width: Int, at time: TimeInterval) throws {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: file.path)
    }
    try draw(20, at: 1)
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    app.sessions = [Session(id: "a", worktreeId: "w", cwd: folder.path, command: "claude", agent: "claude")]
    let found = await model.files(ChatMarkdown.blocks("> ![Waiting](<a b.png>)\n\n![Gone](gone.png)"))
    #expect(found.mapValues(\.path) == ["a b.png": (file.path as NSString).standardizingPath])
    #expect(await model.picture(file)?.size.width == 20)
    try draw(30, at: 2)
    #expect(await model.picture(file)?.size.width == 30)
    try FileManager.default.removeItem(at: file)
    #expect(await model.picture(file) == nil)
}

/// The picture clicked shows as soon as it is read, and not after every other one of its run; the others follow, the
/// nearest first, until the preview is closed.
@MainActor @Test(arguments: [(Int.max, ["look 2", "3", "1", "4", "0"]), (1, ["look 2", "3"])])
func aPictureIsShownBeforeTheOthersAreRead(open: Int, shown: [String]) async {
    let pictures = (0..<5).map { ChatPicture(step: "s", index: $0) }
    var seen: [String] = [], read = 0
    await ChatModel.look(
        through: pictures, from: pictures[2],
        file: { picture in
            read += 1
            return URL(fileURLWithPath: "/\(picture.index)")
        },
        show: { files, index in
            #expect(read == 1 && files.compactMap { $0?.lastPathComponent } == ["2"])
            seen.append("look \(index)")
            return 7
        },
        came: { file, index, look in
            #expect(look == 7 && file.lastPathComponent == "\(index)")
            seen.append("\(index)")
            return seen.count <= open
        })
    #expect(seen == shown)
}

@Test func findMarksEveryMatch() {
    let marked = ChatWords.marked(AttributedString("One one ONE two"), "one")
    #expect(marked.runs.filter { $0.backgroundColor != nil }.count == 3)
}

extension OneAtATime {
    /// ⌘F in the field looks through the chat it stands in; a field that stands in nothing to look through offers none.
    @Test func findInTheFieldIsPassedOn() throws {
        final class Page: NSView {
            var asked = 0
            @objc func performFindPanelAction(_ sender: Any?) { asked += 1 }
        }
        let item = NSMenuItem(
            title: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
        for page in [Page(), NSView()] {
            let window = NSWindow(
                contentRect: .init(x: 0, y: 0, width: 300, height: 100), styleMask: .titled, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            let prompt = StartPrompt(placeholder: "", accessibilityLabel: "Message", size: 13)
            page.addSubview(prompt)
            window.contentView = page
            prompt.focus()
            let text = try #require(window.firstResponder as? NSTextView)
            #expect(text.validateUserInterfaceItem(item) == (page is Page))
            text.performFindPanelAction(item)
            #expect((page as? Page)?.asked ?? 1 == 1)
        }
    }

    /// What the agent says while the user reads further up doesn't move the page; at its end the page follows.
    /// It doesn't either when something on it was just opened by hand, so what was clicked stays under the pointer.
    @Test(arguments: [(true, false), (false, false), (false, true)])
    func newWordsMoveThePageOnlyAtItsEnd(up: Bool, opened: Bool) async throws {
        let app = BareApp().app, model = ChatModel(id: "a", app: app)
        app.sessions = [Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude")]
        let long = (0..<60).map { answer("a\($0)", "Line \($0)", Double($0), Double($0)) }
        model.show(.init(turns: long, more: false, known: true))
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 500, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: app), field: ChatField.Handle()))
        view.sizingOptions = []
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let scroll = try #require(
            view.allSubviews(of: NSScrollView.self).max { $0.frame.height < $1.frame.height })
        func below() -> CGFloat {
            view.layoutSubtreeIfNeeded()
            return (scroll.documentView?.frame.height ?? 0) - scroll.documentVisibleRect.maxY
        }
        #expect(try await waitFor(5) { abs(below()) < 2 })
        if up {
            // As a wheel does it, which is how the page tells it from its own moves. The page moves some 40 ms later; a
            // turn of the wheel it didn't follow (seen on CI) is made again, as a hand would.
            var turned = Date.distantPast
            #expect(
                try await waitFor(5) {
                    if below() > 100 { return true }
                    guard Date().timeIntervalSince(turned) > 1 else { return false }
                    turned = Date()
                    for _ in 0..<5 {
                        let wheel = CGEvent(
                            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 100, wheel2: 0,
                            wheel3: 0)
                        scroll.scrollWheel(with: try #require(wheel.flatMap(NSEvent.init(cgEvent:))))
                    }
                    return false
                })
        }
        model.holds = opened
        _ = below()
        let before = scroll.documentVisibleRect.minY, height = scroll.documentView?.frame.height ?? 0
        model.show(.init(turns: long + [answer("new", "More\n\nand more", 90, 91)], more: false, known: true))
        #expect(
            try await waitFor(5) {
                _ = below()
                return (scroll.documentView?.frame.height ?? 0) > height
            })
        if up || opened {
            #expect(abs(scroll.documentVisibleRect.minY - before) < 2)
        } else {
            #expect(try await waitFor(5) { abs(below()) < 2 })
        }
    }
}

/// A subagent's row names what it was started for as soon as its transcript says so, and its last step in words.
@Test(arguments: [
    ("Read", "/p/Retry.swift", "Reading Retry.swift"), ("Grep", "release()", "Searching for release()"),
    ("Bash", "cd /p && swift test", "Running swift test"), ("mcp__docs__search", "retry", nil)
])
@MainActor func aSubagentAtWorkSaysWhatItDoes(tool: String, detail: String, words: String?) {
    let app = BareApp().app, run = Subagent(id: "s", kind: "Explore", task: nil)
    let work = SubagentWork(run, of: "a", in: app)
    #expect(work.task == "Explore")
    let step = SubagentStep(tool: tool, detail: detail, at: Date())
    app.land(SubagentsEvent(session: "a", steps: ["s": .init(step: step, touched: Date(), task: "Check the code")]))
    #expect(work.task == "Check the code")
    let said = work.step { SessionStep(tool: $0.tool, detail: $0.detail)?.words ?? "none" }
    #expect(said == words ?? "none")
}

/// A command's time and output go with the turn: once the agent rests, what was heard last isn't shown.
@Test @MainActor func aCommandShowsOnlyWhileTheAgentWorks() {
    let app = BareApp().app, model = ChatModel(id: "a", app: app)
    var session = Session(id: "a", worktreeId: "w", cwd: "/p", command: "claude", agent: "claude", status: .working)
    app.sessions = [session]
    app.land(ConversationEvent(session: "a", version: "1", running: .init(since: at(1), lines: ["ok"])))
    #expect(model.running?.lines == ["ok"])
    session.status = .done
    app.sessions = [session]
    #expect(model.running == nil)
}

/// A table's row is as high as its words: a short cell keeps to one line, in a wide chat and in a narrow one, where the
/// table scrolls. SwiftUI's grid used to measure it at a third of the width, and left an empty line under it.
@Test(arguments: [560.0, 180]) @MainActor func aShortCellTakesOneLine(width: CGFloat) {
    let model = ChatModel(id: "a", app: BareApp().app)
    func height(_ covers: String) -> CGFloat {
        let text = "| Team | People | Covers |\n|---|---|---|\n| Sales | 4 | \(covers) |\n| Design | 2 | The site |"
        let answer = AnswerText(
            turn: "a", blocks: ChatMarkdown.blocks(text), code: .orange, needle: "", model: model)
        return NSHostingView(rootView: answer.frame(width: width)).fittingSize.height
    }
    #expect(height("New customers, renewals") == height("Chat"))
    #expect(height("Everything about the invoices, the refunds and those who pay twice") > height("Chat"))
}
