import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpKit

/// A window that isn't shown, with `pane` and an empty pane beside it, each `width` wide.
@MainActor func halves(_ pane: NSView, _ width: CGFloat) -> NSWindow {
    let split = EqualizingSplitView(frame: NSRect(x: 0, y: 0, width: 2 * width + 1, height: 600))
    (split.isVertical, split.dividerStyle) = (true, .thin)
    let window = NSWindow(contentRect: split.frame, styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = split
    for half in [pane, NSView()] {
        half.frame.size = NSSize(width: width, height: 600)
        split.addArrangedSubview(half)
    }
    window.layoutIfNeeded()
    return window
}

@MainActor extension NSTextField {
    /// Whether all its words show, at the width it has.
    var showsAll: Bool {
        guard let asked = cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: frame.width, height: 1000)) else {
            return false
        }
        return asked.width <= frame.width + 1 && asked.height <= frame.height + 1
    }
}

/// Makes the window as wide as a drag of its edge does, so that each half is `width`.
@MainActor func drag(_ window: NSWindow, to width: CGFloat) {
    window.setContentSize(NSSize(width: 2 * width + 1, height: 600))
    window.layoutIfNeeded()
}

/// The strip of a reached limit takes nothing from the pane beside it and covers nothing of the chat, whose field stays
/// in sight. Its words are whole at each width the pane is dragged to: beside the buttons where there's room, else over
/// them, and the second button is in the first one's menu once their line is too short for both.
@MainActor @Test(arguments: [320, 900] as [CGFloat])
func aReachedLimitKeepsToItsPane(first: CGFloat) async throws {
    let known = KnownPages(["codex"]), app = BareApp().app
    #expect(app.catalog.installed.map(\.id) == ["codex"])   // read once, so no other test sees it
    known.end()
    var session = Session(
        id: "limit\(Int(first))", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .waiting)
    session.title = "Upload queue"
    app.upsert(session)
    let pane = PaneView(session: session, app: app)
    pane.showChat(true)
    let window = halves(pane, first), chat = try #require(pane.chat).view, whole = chat.frame

    session.limitHit = LimitHit(kind: "5-hour", resets: "in 3h", at: Date())
    app.upsert(session)
    pane.update(session)
    #expect(try await waitFor { pane.allSubviews(of: LimitStrip.self).first?.isHidden == false })
    let strip = try #require(pane.allSubviews(of: LimitStrip.self).first)
    let words = strip.allSubviews(of: NSTextField.self).prefix(2)   // not a button's own
    #expect(words.first?.stringValue == "Upload queue hit its 5-hour limit")
    let handOff = try #require(strip.allSubviews(of: NSComboButton.self).first)
    let later = try #require(strip.allSubviews(of: NSButton.self).first { $0.title.hasPrefix("Continue at ") })
    for width in [first, 900, 560, 420, 320, 420, 560, 900, first] {
        drag(window, to: width)
        let oneRow = width == 900, inMenu = handOff.menu.items.last?.title.hasPrefix("Continue at ") == true
        #expect(pane.frame.width == width && strip.frame.width <= width)
        #expect(chat.frame.height > 300 && chat.frame.minY >= strip.convert(strip.bounds, to: pane).maxY)
        #expect(words.last?.stringValue.contains("esets at ") == true && words.allSatisfy(\.showsAll), "\(width)")
        #expect(words.last?.stringValue.contains("The work so far") == oneRow)
        let ends = words[0].convert(words[0].bounds, to: strip).maxX
        #expect((ends < handOff.convert(handOff.bounds, to: strip).minX) == oneRow, "\(width)")
        // Between the two, whether the reset is today decides: another day's has its date too.
        #expect(later.isHidden == inMenu && (inMenu || width != 320) && !(inMenu && oneRow), "\(width)")
    }

    // Told to go on, it has the tick for every later limit beside Cancel, and room for its words.
    session.continueAt = session.limitHit?.goesOnAt
    app.upsert(session)
    let always = try #require(strip.allSubviews(of: NSButton.self).first { $0.title == "After every limit" })
    let cancel = try #require(strip.allSubviews(of: NSButton.self).first { $0.title == "Cancel" })
    #expect(try await waitFor { !cancel.isHidden })
    for width in [900, 320, first] {
        drag(window, to: width)
        #expect(!always.isHidden && handOff.isHidden && later.isHidden && always.state == .off)
        #expect(always.convert(always.bounds, to: cancel).maxX <= 0 && strip.frame.width <= width)
        #expect(words.last?.stringValue.hasPrefix("It goes on at ") == true && words.allSatisfy(\.showsAll))
    }

    drag(window, to: 900)
    always.title = "After every limit, each day anew, too"
    for width in [320, 900, first] {   // over Cancel where their line is too short for both
        drag(window, to: width)
        let tick = always.convert(always.bounds, to: strip), end = cancel.convert(cancel.bounds, to: strip)
        #expect((tick.maxX > end.minX) == (width == 320) && end.maxX <= strip.bounds.width, "\(width)")
    }

    session.limitHit?.settled = true
    app.upsert(session)
    #expect(try await waitFor { strip.isHidden })
    window.layoutIfNeeded()
    #expect(chat.frame == whole)
}

/// The database card's link stands over its buttons as soon as their line is too short, so Allow stays inside the card.
@MainActor @Test func theDatabaseCardKeepsItsButtons() throws {
    let app = BareApp().app, session = Session(id: "db", worktreeId: "w", cwd: "/", command: "claude", agent: "claude")
    let pane = PaneView(session: session, app: app), card = DatabaseAskCard(app: app, worktree: "w")
    pane.overlay(card)
    let window = halves(pane, 900)
    card.say(
        DatabaseRun(id: "r", database: "shop", sql: "DELETE FROM orders", session: "s", at: Date(), state: .asks), nil)
    card.isHidden = false
    for width in [900, 420, 320, 220, 320, 420, 900] as [CGFloat] {
        drag(window, to: width)
        let allow = try #require(card.buttons.views.last), link = card.showButton
        #expect(pane.frame.width == width && allow.convert(allow.bounds, to: card).maxX < card.frame.width)
        #expect((link.superview === card.buttons) == (width > 220), "\(width)")
        #expect(link.convert(link.bounds, to: card).maxX < card.frame.width)
    }
}

/// The find card narrows its field, and then goes past the edge, before it takes room from the pane beside it.
@MainActor @Test(arguments: [(260, true), (320, true), (600, false)] as [(CGFloat, Bool)])
func theFindCardKeepsToItsPane(width: CGFloat, narrowed: Bool) {
    let pane = NSView(), text = NSView(), card = FindCard()
    pane.pin(text)
    card.float(in: pane, top: text)
    let window = halves(pane, width)
    window.layoutIfNeeded()
    #expect(pane.frame.width == width && (card.frame.minX >= 0) == (width > 260) && card.frame.maxX < width)
    #expect((card.field.frame.width < FindCard.fieldWidth) == narrowed)
}

/// Under an agent at work there is no "Session ended" for VoiceOver, and no key goes to Restart.
@MainActor @Test(arguments: [(AgentStatus.working, false), (.exited, true)])
func theEndedBarIsReadOnceItShows(status: AgentStatus, shows: Bool) {
    let app = BareApp().app
    let session = Session(id: "end", worktreeId: "w", cwd: "/", command: "zsh", agent: "shell", status: status)
    app.upsert(session)
    let pane = PaneView(session: session, app: app), window = halves(pane, 420)
    pane.update(session)
    window.layoutIfNeeded()
    #expect(spoken(in: pane).contains { $0.spokenWords == "Session ended" } == shows)
}

/// The line of a run under a chat leaves its pane as wide as it was, however long the run's name: the name is cut, and
/// Open in Tab goes where even that isn't enough.
@MainActor @Test func aRunUnderAChatKeepsToItsPane() async throws {
    let app = BareApp().app, chat = Session(id: "runs", worktreeId: "w", cwd: "/", command: "claude", agent: "claude")
    var run = Session(id: "run", worktreeId: "w", cwd: "/", command: "swift test", status: .working)
    (run.title, run.startedBy) = ("Run the tests of the upload queue on a slow network, again and again", chat.id)
    app.sessions = [chat, run]
    let pane = PaneView(session: chat, app: app), window = halves(pane, 900)
    let bar = try #require(pane.allSubviews(of: CommandsBar.self).first)
    let header = try #require(bar.allSubviews(of: Header.self).first)
    #expect(try await waitFor { !bar.isHidden })
    for width in [900, 420, 320, 220, 420, 900] as [CGFloat] {
        drag(window, to: width)
        header.showPointer(hovering: true, pressed: false)   // the pointer brings no button back
        window.layoutIfNeeded()
        let ends = [header.stop, header.toTab].filter { !$0.isHidden }.map { $0.convert($0.bounds, to: bar).maxX }
        #expect(pane.frame.width == width && ends.allSatisfy { $0 < width }, "\(width)")
        #expect(ends.count == (width == 220 ? 1 : 2), "\(width)")
    }
}

/// The bar under an ended terminal leaves its pane as wide as it was, however long the command it names.
@MainActor @Test func aLongCommandLeavesItsPaneAsWideAsItWas() throws {
    let app = BareApp().app, line = "swift test --filter UploadQueueCoordinatorRetryTests --parallel --num-workers 4"
    var session = Session(id: "cut", worktreeId: "w", cwd: "/", command: "zsh", agent: "shell", status: .exited)
    session.shellCommand = ShellCommand(line: line, started: Date(), cut: Date())
    app.upsert(session)
    let pane = PaneView(session: session, app: app), window = halves(pane, 150)
    pane.update(session)
    window.layoutIfNeeded()
    #expect(pane.frame.width == 150)   // too narrow even for the buttons
    drag(window, to: 320)
    #expect(pane.endedLabel.stringValue.hasPrefix(line) && pane.frame.width == 320)
    let close = try #require(pane.allSubviews(of: NSButton.self).first { $0.title == "Close" })
    #expect(close.convert(close.bounds, to: pane).maxX <= 320 && pane.endedLabel.allowsExpansionToolTips)
}
