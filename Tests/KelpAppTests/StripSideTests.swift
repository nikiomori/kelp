import AppKit
import Core
import TestSupport
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpKit

/// Counts the trackpad's clicks.
final class Taps: NSObject, NSHapticFeedbackPerformer {
    var count = 0
    func perform(
        _ pattern: NSHapticFeedbackManager.FeedbackPattern, performanceTime: NSHapticFeedbackManager.PerformanceTime
    ) { count += 1 }
}

/// A strip behind the left edge, with three projects to put chats in.
@MainActor private final class Side {
    let rig = BareApp(), strip: AgentStrip, taps = Taps()
    var app: AppModel { rig.app }

    init(y: CGFloat = 200) {
        _ = NSApplication.shared
        StripPlace.save(StripPlace(corner: .bottomLeft, display: nil, edge: .left, y: y))
        strip = AgentStrip(app: rig.app)
        strip.front = { false }
        strip.animates = false
        strip.haptics = taps
        for name in ["site", "docs"] {
            let project = Repo(name: name, path: "/tmp/kelp-bare/\(name)")
            var workspace = Worktree(repoId: project.id, branch: "main", path: project.path)
            workspace.id = name
            rig.app.repos.append(project)
            rig.app.worktrees.append(workspace)
        }
        strip.start()
    }

    func chat(_ place: String, _ status: AgentStatus, _ summary: String = "", at: TimeInterval = 1) -> Session {
        var s = Session(id: place, cwd: "/", command: "x", agent: "claude", status: status, summary: summary)
        s.worktreeId = place
        s.title = "Fix \(place)"
        s.unread = status == .done
        s.statusAt = Date(timeIntervalSince1970: at)
        return s
    }

    var face: StripSide.Face { strip.side.face }
    /// The session a line is out for.
    var line: String? { if case .line(let item, _) = face { item.session } else { nil } }
    /// The width that is out of the edge.
    var out: CGFloat { (strip.frame?.width ?? 0) - 1 }
    var words: [String] {
        strip.panel?.contentView?.allSubviews(of: NSTextField.self).map(\.stringValue).filter { !$0.isEmpty } ?? []
    }
    func controls() -> [StripControl] { strip.panel?.contentView?.allSubviews(of: StripControl.self) ?? [] }

    func shows(_ sessions: [Session]) async throws {
        app.sessions = sessions
        try await waitFor { self.strip.isShowing && self.strip.state.items.count == sessions.count }
    }
    func end() {
        app.sessions = []
        strip.refresh()
        StripPlace.save(nil)
    }
}

extension StripPlaceTests {
    /// A question comes out as a line, and then waits as the thin tab until it is answered.
    @Test func aQuestionComesOutAsALineAndGoesBackToTheTab() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([
            side.chat("site", .waiting, "Allow npm test?"), side.chat("docs", .waiting, "Allow ls?", at: 2)
        ])
        #expect(side.line == "site" && side.words.contains("Allow npm test?") && side.words.contains("+1"))
        #expect(side.strip.frame?.height == StripButton.stripHeight && side.out > 100)
        // Flat against the edge, round on the side away from it.
        #expect(side.strip.side.ground.layer?.maskedCorners == [.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
        side.strip.lineOver()
        #expect(side.line == "docs")   // one after another
        side.strip.lineOver()
        #expect(side.face == .tab && side.out == StripModel.sliver)
        side.app.sessions = []
        #expect(try await waitFor { !side.strip.isShowing })   // nothing going on, nothing at the edge
    }

    /// The pointer resting on the strip opens the card with a tap and leaves the keyboard alone; away from it, the card
    /// goes back.
    @Test func thePointerRestingOnTheStripOpensTheCard() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .waiting, "Allow npm test?"), side.chat("docs", .working)])
        side.strip.hoverSide(true)
        #expect(side.strip.card == nil)   // not at once: the pointer may only pass by
        #expect(try await waitFor { side.strip.card != nil })
        #expect(side.face == .card("site") && side.out == StripSide.cardWidth && side.taps.count == 1)
        #expect(side.words.contains("npm test") && side.controls().count == 2)
        // Without the keyboard the system would leave Allow as grey as Deny, so it stands on a fill of its own.
        #expect(side.strip.panel?.isKeyWindow == false && side.strip.card?.allow?.layer?.backgroundColor != nil)
        side.strip.hoverSide(false)
        #expect(try await waitFor { side.face == .tab })
        #expect(side.strip.card == nil && side.out == StripModel.sliver)
    }

    /// Brushing past the edge opens nothing.
    @Test func aPointerPassingByOpensNothing() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .working)])
        side.strip.hoverSide(true)
        side.strip.hoverSide(false)
        #expect(side.face == .tab && side.strip.side.hovering?.isValid == false)   // nothing left to open it
    }

    /// A newer question doesn't take the place of the one under the pointer. It comes once that one is left, and after
    /// an answer the card goes on to it.
    @Test func newsWaitsWhileACardIsOpen() async throws {
        let side = Side()
        defer { side.end() }
        let first = side.chat("site", .waiting, "Allow npm test?"),
            second = side.chat("docs", .waiting, "Allow ls?", at: 2)
        try await side.shows([first])
        side.strip.openSide()
        try await side.shows([first, second])
        #expect(side.face == .card("site") && side.words.contains("1 of 2"))
        side.strip.fold()
        #expect(side.line == "docs")
        side.strip.lineOver()
        side.strip.openSide()
        #expect(side.face == .card("site"))
        side.strip.card?.onEnd(.answered)
        #expect(side.face == .card("docs"))
        side.strip.card?.onEnd(.answered)
        #expect(side.face == .tab)
    }

    /// The agent asks something else while its card is up: that question gets a card of its own, which arms again.
    @Test func anotherQuestionFromTheSameAgentGetsItsOwnCard() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .waiting, "Allow npm test?")])
        side.strip.openSide()
        let card = try #require(side.strip.card)
        side.app.sessions = [side.chat("site", .waiting, "Allow rm -rf build?", at: 2)]
        #expect(try await waitFor { side.strip.card?.question == "Allow rm -rf build?" })
        #expect(side.strip.card !== card && side.strip.card?.allow?.isEnabled == false)
        side.app.sessions = [side.chat("site", .working, at: 3)]   // answered in its terminal
        #expect(try await waitFor { side.face == .tab && side.strip.card == nil })
    }

    /// Finished work says so in a line, whatever Comes Up For is, then leaves a dot until its chat is looked at.
    @Test func finishedWorkSaysWhatItDidOnce() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("docs", .working)])
        #expect(side.face == .tab)
        side.app.sessions = [side.chat("docs", .done, "rewrote the page", at: 2)]
        #expect(try await waitFor { side.line == "docs" })
        #expect(side.words.contains("Done: rewrote the page"))
        side.strip.lineOver()
        #expect(side.face == .tab && side.strip.isShowing)
        side.strip.openSide()
        #expect(side.line == "docs")   // the pointer on the dot reads it again
        side.strip.clickSide()
        #expect(side.face == .card("docs"))   // and a click answers it
        side.strip.fold()
        side.app.sessions[0].unread = false
        #expect(try await waitFor { !side.strip.isShowing })
    }

    /// While agents only work, the strip opens into who works and on what.
    @Test func workGoingOnOpensIntoAList() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .working), side.chat("docs", .working)])
        side.strip.openSide()
        #expect(side.words == ["site", "Fix site", "docs", "Fix docs"])
        #expect(side.out == StripSide.listWidth && side.strip.card == nil && side.taps.count == 0)
        var asks = side.chat("site", .waiting, "Allow npm test?", at: 2)
        asks.id = "second"
        side.app.sessions.append(asks)
        #expect(try await waitFor { side.words.contains("Allow npm test?") })   // its row says it; the list stays
        side.strip.side.view.subviews.last?.allSubviews(of: StripControl.self).first?.clicked()
        #expect(side.strip.card?.question == "Allow npm test?")
    }

    /// A click on another project over the card shows its agent.
    @Test func aProjectOverTheCardShowsItsAgent() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .waiting, "Allow npm test?"), side.chat("docs", .working)])
        side.strip.openSide()
        let page = try #require(side.strip.side.page)
        page.allSubviews(of: StripControl.self).last?.clicked()
        #expect(side.face == .card("docs") && side.words.contains("Fix docs"))
        #expect(side.strip.card?.allow == nil)
    }

    /// What was typed in a card that went back is there when it opens again, and gone once sent.
    @Test func aReplyHalfTypedIsKept() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .error, "Build failed")])
        side.strip.openSide()
        side.strip.card?.reply.stringValue = "Try again wi"
        side.strip.fold()
        side.strip.openSide()
        #expect(side.strip.card?.reply.stringValue == "Try again wi")
        side.strip.fold()
        // A question's card has nowhere to show it, so it waits for one that has.
        side.app.sessions = [side.chat("site", .waiting, "Allow npm test?", at: 2)]
        #expect(try await waitFor { side.strip.state.items.first?.cell == .asks })
        side.strip.openSide()
        side.strip.fold()
        side.app.sessions = [side.chat("site", .error, "Build failed", at: 3)]
        #expect(try await waitFor { side.strip.state.items.first?.cell == .failed })
        side.strip.openSide()
        #expect(side.strip.card?.reply.stringValue == "Try again wi")
        side.strip.card?.onEnd(.answered)
        side.strip.openSide()
        #expect(side.strip.card?.reply.stringValue == "")
    }

    /// The agent moves on while a reply to it is being typed: the card and the keyboard stay where they are, so the
    /// rest of the words don't go to another agent, or ⏎ to an Allow. What came up waits until the reply is sent.
    @Test(arguments: [AgentStatus.working, .waiting])
    func aReplyBeingTypedKeepsItsCard(_ status: AgentStatus) async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .error, "Build failed"), side.chat("docs", .waiting, "Which page?")])
        side.strip.openCard(try #require(side.strip.state.items.first { $0.session == "site" }))
        side.strip.clickSide()
        let card = try #require(side.strip.card)
        card.reply.currentEditor()?.insertText("Try again")
        #expect(
            card.reply.stringValue == "Try again" && side.strip.panel?.firstResponder === card.reply.currentEditor())
        side.app.sessions[0] = side.chat("site", status, "Allow npm test?", at: 2)
        try await waitFor { side.strip.state.items.first { $0.session == "site" }?.cell != .failed }
        side.strip.refresh()
        #expect(side.strip.card === card && card.reply.currentEditor() != nil)
        side.strip.card?.onEnd(.answered)
        #expect(side.face == .card("docs"))   // the question that waited longest
    }

    /// The pointer on the tab brings it out a little at once, up and down as well, with its mark still in the middle.
    /// Passing by, it goes back.
    @Test func theTabAnswersThePointerAtOnce() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .working)])
        let rest = try #require(side.strip.frame)
        side.strip.hoverSide(true)
        let touched = try #require(side.strip.frame)
        #expect(side.face == .tab && side.taps.count == 0)
        #expect(touched == NSRect(x: rest.minX, y: rest.minY - 3, width: rest.width + 6, height: rest.height + 6))
        let view = side.strip.side.view
        view.layoutSubtreeIfNeeded()
        let mark = try #require(view.allSubviews(of: StripGlint.self).first)
        #expect(abs(mark.frame.midY - view.bounds.midY) < 1 && abs(mark.frame.midX - view.bounds.midX) < 1.5)
        side.strip.hoverSide(false)
        #expect(side.strip.frame == rest)
        // Let go where it is while touched, it doesn't sink by what the touch added.
        side.strip.hoverSide(true)
        #expect(side.strip.tucked()?.y == side.strip.place?.y)
    }

    /// The strip changes size under the pointer, and AppKit may say the pointer left while it is still there. The strip
    /// stays out and opens in its time, and goes back once the pointer is really away, even if no other exit comes.
    @Test func anExitWithThePointerStillOnTheStripIsNotOne() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .waiting, "Allow npm test?")])
        side.strip.lineOver()
        let rest = try #require(side.strip.frame), hover = try #require(side.strip.side.view.onHover)
        side.strip.pointer = { NSPoint(x: rest.midX, y: rest.midY) }
        hover(true)
        let touched = side.strip.frame, opens = side.strip.side.hovering
        for _ in 0..<3 {
            hover(false)
            #expect(side.strip.frame == touched)
            hover(true)
        }
        hover(false)
        #expect(side.strip.side.hovering === opens && opens?.isValid == true)   // the wait to open didn't start again
        #expect(try await waitFor { side.face == .card("site") })
        side.strip.pointer = { NSPoint(x: rest.midX + 2 * StripSide.cardWidth, y: rest.midY) }
        #expect(try await waitFor { side.face == .tab && side.strip.frame == rest })
    }

    /// Wherever along the edge the strip stands, touched it still covers where it rested: at the top of the screen it
    /// slid out from under the pointer and back.
    @Test(arguments: [0, 200, 100_000]) func aTouchedTabStaysUnderThePointer(_ y: CGFloat) async throws {
        let side = Side(y: y)
        defer { side.end() }
        try await side.shows([side.chat("site", .working)])
        let rest = try #require(side.strip.frame)
        side.strip.hoverSide(true)
        #expect(side.strip.frame?.contains(rest) == true)
    }

    /// A line comes out a little further under the pointer too, and stays as tall.
    @Test func aLineAnswersThePointerAtOnce() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .waiting, "Allow npm test?")])
        let rest = try #require(side.strip.frame)
        side.strip.hoverSide(true)
        #expect(side.line == "site" && side.strip.frame == rest.insetBy(dx: -3, dy: 0).offsetBy(dx: 3, dy: 0))
    }

    /// A reply that can't be sent stays in the card with the reason under it, until it is changed or sent.
    @Test func aReplyThatIsNotSentStaysInTheCard() async throws {
        let side = Side(), deliver = StripCard.deliver
        var errors: [Error] = [RPCError.halfTyped("Not sent"), RPCError.internalError("no service")]
        var sent: [String] = []
        StripCard.deliver = { _, send in
            sent.append(send.text)
            return errors.isEmpty ? nil : errors.removeFirst()
        }
        defer {
            StripCard.deliver = deliver
            side.end()
        }
        try await side.shows([side.chat("site", .error, "Build failed")])
        side.strip.openSide()
        side.strip.clickSide()
        let card = try #require(side.strip.card), height = side.strip.frame?.height ?? 0
        card.reply.currentEditor()?.insertText("Try again")
        card.send()
        #expect(try await waitFor { card.unsent != nil })
        #expect(card.unsent?.stringValue == "Not sent: site has a line you typed and haven’t sent.")
        #expect(side.strip.card === card && card.reply.stringValue == "Try again")
        #expect((side.strip.frame?.height ?? 0) > height)
        #expect(card.reply.currentEditor()?.selectedRange == NSRange(location: 9, length: 0))   // typing goes on
        card.send()
        #expect(try await waitFor { card.unsent?.stringValue == "Not sent: no service" })
        card.reply.currentEditor()?.insertText(", please")
        #expect(card.unsent == nil && side.strip.frame?.height == height)
        card.send()
        #expect(try await waitFor { side.face == .tab })
        #expect(sent == ["Try again", "Try again", "Try again, please"])
        side.strip.openSide()
        #expect(side.strip.card?.reply.stringValue == "")   // it was sent, so it isn't kept
    }

    /// The card goes back while its reply is on the way. If the reply isn't sent, the words wait for the next time, and
    /// if it is, they don't.
    @Test(arguments: [true, false])
    func aReplyOnTheWayAsTheCardGoesBack(_ arrives: Bool) async throws {
        let side = Side(), deliver = StripCard.deliver
        let (answer, answers) = AsyncStream.makeStream(of: Void.self)
        var done = false
        StripCard.deliver = { _, _ in
            for await _ in answer { break }
            done = true
            return arrives ? nil : RPCError.internalError("no service")
        }
        defer {
            StripCard.deliver = deliver
            side.end()
        }
        try await side.shows([side.chat("site", .error, "Build failed")])
        side.strip.openSide()
        side.strip.card?.reply.stringValue = "Try again"
        side.strip.card?.send()
        side.strip.fold()
        answers.yield()
        #expect(try await waitFor { done && (side.strip.side.drafts["site"] == nil) == arrives })
        #expect(side.face == .tab)
        side.strip.openSide()
        #expect(side.strip.card?.reply.stringValue == (arrives ? "" : "Try again"))
    }

    /// A click on the card takes the keyboard, and the strip gives it back as it folds, without leaving the edge.
    @Test func foldingGivesTheKeyboardBack() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([side.chat("site", .waiting, "Allow npm test?")])
        side.strip.openSide()
        let panel = try #require(side.strip.panel)
        side.strip.clickSide()
        #expect(panel.isKeyWindow)
        side.strip.fold()
        #expect(!panel.isKeyWindow && panel.isVisible && side.face == .tab)
    }

    /// Later puts the question off: its mark goes, and the card with it.
    @Test func laterTakesTheQuestionOffTheEdge() async throws {
        let side = Side()
        defer { side.end() }
        try await side.shows([
            side.chat("site", .waiting, "Allow npm test?"), side.chat("docs", .waiting, "Allow ls?", at: 2)
        ])
        side.strip.openSide()
        side.strip.card?.onEnd(.later)
        #expect(side.strip.card == nil && side.strip.state.items.map(\.session) == ["docs"])
    }
}

/// Over a card there is room for a few projects: the one it is about and the loudest stay, in their usual order.
@MainActor @Test func theLoudestProjectsStandOverACard() {
    let cells: [DockFace.Cell] = [.working, .working, .asks, .working, .failed, .working, .done]
    let items = cells.enumerated().map { StripItem(workspace: "\($0)", name: "", cell: $1, session: "", since: Date()) }
    let (heads, rest) = StripHeads.fitting(items, shown: "5")
    #expect(heads.count == StripHeads.most && rest == 2)
    #expect(Set(heads.map(\.workspace)).isSuperset(of: ["2", "4", "5", "6"]))
    #expect(heads.map(\.workspace) == heads.map(\.workspace).sorted())
}
