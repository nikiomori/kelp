import AppKit
import Core
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

private let area = NSRect(x: 0, y: 0, width: 2000, height: 1200)

private func item(_ cell: DockFace.Cell, _ session: String, at: TimeInterval = 0) -> StripItem {
    StripItem(
        workspace: session, name: session, cell: cell, session: session, words: "Allow npm test?",
        since: Date(timeIntervalSince1970: at))
}

@MainActor @Test func aStripLetGoPastASideHidesBehindIt() {
    func edge(_ x: CGFloat) -> StripEdge? {
        StripModel.edge(dropped: NSRect(x: x, y: 300, width: 120, height: 40), in: area)
    }
    #expect(edge(1930) == .right)   // 50 of 120 past: more than a third
    #expect(edge(1900) == nil)   // 20 past: it goes to a corner
    #expect(edge(-50) == .left)
    #expect(edge(8) == nil)
}

@MainActor @Test func aSideWithAnotherScreenPastItIsNoEdge() {
    let other = NSRect(x: 2000, y: 0, width: 1600, height: 1000)
    #expect(!StripModel.outer(.right, of: area, among: [other]))
    #expect(StripModel.outer(.left, of: area, among: [other]))
    #expect(StripModel.outer(.right, of: area, among: [NSRect(x: 2000, y: 1300, width: 800, height: 600)]))   // above it, not beside
}

/// Dragged along its edge a strip stays behind it; only dragged clear of it does it come out to a corner.
@MainActor @Test func aStripBehindAnEdgeStaysThereUntilItIsDraggedClear() {
    func edge(_ x: CGFloat, from: StripEdge) -> StripEdge? {
        StripModel.edge(dropped: NSRect(x: x, y: 300, width: 13, height: 40), in: area, from: from)
    }
    #expect(edge(20, from: .left) == .left && edge(1970, from: .right) == .right)
    #expect(edge(60, from: .left) == nil && edge(1900, from: .right) == nil)
}

/// Behind an edge, what is out stands on the edge itself and grows inwards and up, whole on the screen.
@MainActor @Test func aStripBehindAnEdgeGrowsOutOfIt() {
    let tab = NSSize(width: StripModel.sliver, height: 40), card = NSSize(width: 352, height: 150)
    func out(_ size: NSSize, _ edge: StripEdge, y: CGFloat = 300) -> NSRect {
        StripModel.tucked(size, in: area, edge: edge, y: y).intersection(area)
    }
    #expect(out(tab, .left) == NSRect(x: 0, y: 300, width: 12, height: 40))
    #expect(out(card, .left) == NSRect(x: 0, y: 300, width: 352, height: 150))
    #expect(out(tab, .right) == NSRect(x: 1988, y: 300, width: 12, height: 40))
    #expect(out(card, .right) == NSRect(x: 1648, y: 300, width: 352, height: 150))
    #expect(out(card, .left, y: 1150).maxY == 1200 - StripModel.margin)
}

/// News comes out once each, a question first; finished work only when Comes Up For takes it in, work going on never.
@MainActor @Test func newsComesOutOnceAsLoudAsWhatBringsTheStripUp() {
    let ask = item(.asks, "a", at: 5), fail = item(.failed, "b", at: 1), done = item(.done, "c")
    #expect(StripModel.news([fail, ask, done], told: []).map(\.session) == ["a", "b"])   // a question before a failure
    #expect(StripModel.news([fail, ask], told: [StripModel.newsKey(ask)]).map(\.session) == ["b"])
    #expect(StripModel.news([done, item(.working, "d")], told: []).isEmpty)
    #expect(
        StripModel.news([done, item(.working, "d")], told: [], upTo: StripModel.loudest("all")).map(\.session) == ["c"])
    #expect(StripModel.news([fail], told: [], upTo: StripModel.loudest("questions")).isEmpty)
    var again = ask
    again.since = Date(timeIntervalSince1970: 9)   // the agent asks something else
    #expect(StripModel.news([again], told: [StripModel.newsKey(ask)]).map(\.session) == ["a"])
    #expect(StripModel.stays(.done) < StripModel.stays(.failed) && StripModel.stays(.failed) < StripModel.stays(.asks))
}

/// Takes what the strip tests put on the screen (the row, its card, tip and edge handle: all `StripPanel`s) off it once
/// the suite ends (not after each test: a recursive trait crashes the run). Left up, a strip floats over every app until
/// the whole run ends.
struct StripsPutAway: SuiteTrait, TestScoping {
    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
    ) async throws {
        await MainActor.run { CallWatch.listens = false }
        do { try await function() } catch {
            await Self.putAway()
            throw error
        }
        await Self.putAway()
    }

    @MainActor static func putAway() {
        for case let panel as StripPanel in NSApplication.shared.windows { panel.orderOut(nil) }
    }
}

/// Where the strip stands is one value on this Mac: the tests that save it, and those whose strip reads it as it starts
/// (`extension StripPlaceTests`), go one at a time.
@MainActor @Suite(.serialized, StripsPutAway()) struct StripPlaceTests {
    private func session(_ place: String, _ status: AgentStatus, summary: String = "") -> Session {
        var s = Session(cwd: "/", command: "x", agent: "claude", status: status, summary: summary)
        s.worktreeId = place
        return s
    }

    /// In this suite, because it puts every strip away: run beside another test, it took that test's strip too.
    @Test func aStripATestLeftUpGoesWhenTheTestEnds() async throws {
        let test = try #require(Test.current)
        try await StripsPutAway().provideScope(for: test, testCase: nil) {
            await MainActor.run {
                let panel = StripPanel.floating(NSView(), radius: 4, fullScreen: false)
                panel.setFrame(NSRect(x: 0, y: 0, width: 40, height: 40), display: false)
                panel.orderFrontRegardless()
            }
        }
        #expect(!NSApplication.shared.windows.contains { $0 is StripPanel && $0.isVisible })
    }

    /// The strip is up while Kelp is behind another app, with no main window: a banner that comes then stays out of it.
    @Test func aBannerStaysOutOfTheStrip() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }
        strip.animates = false
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .working)]
        try await settled(strip) { strip.isShowing }
        let before = try #require(strip.frame)
        var gone = false
        Banner.show("Not in the strip", lasts: 0.1, gone: { gone = true })
        let words = strip.panel?.contentView?.allSubviews(of: NSTextField.self).map(\.stringValue) ?? []
        #expect(!words.isEmpty && !words.contains("Not in the strip"))
        try await settled(strip) { gone }
        #expect(strip.frame == before)
    }

    @Test func aDroppedStripGoesToItsCornerAndStaysThere() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }   // behind another app, whatever another test brings forward
        strip.animates = false
        defer { StripPlace.save(nil) }
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .working)]
        try await settled(strip) { strip.isShowing }
        let area = try #require(NSScreen.main?.visibleFrame)
        strip.panelForTests?.setFrameOrigin(NSPoint(x: area.minX + 90, y: area.maxY - 160))
        strip.dropped()
        try await settled(strip)
        let tile = try #require(strip.frame)
        #expect(abs(tile.minX - (area.minX + 8)) < 1 && abs(tile.maxY - (area.maxY - 8)) < 1)
        #expect(StripPlace.load()?.corner == .topLeft)
        rig.app.sessions = [session(rig.workspace.id, .waiting, summary: "Allow npm test?")]
        try await settled(strip) { strip.frame != tile }
        let pill = try #require(strip.frame)
        #expect(abs(pill.minX - tile.minX) < 1 && abs(pill.maxY - tile.maxY) < 1)
    }

    @Test func aStripDroppedPastTheRightSideHidesThere() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }   // behind another app, whatever another test brings forward
        strip.animates = false
        defer { StripPlace.save(nil) }
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .working)]
        try await settled(strip) { strip.isShowing }
        let screen = try #require(NSScreen.main)
        let others = NSScreen.screens.filter { $0 != screen }.map(\.frame)
        guard StripModel.outer(.right, of: screen.frame, among: others) else { return }   // a screen past it on this Mac
        let area = screen.visibleFrame
        let width = try #require(strip.frame).width
        strip.panelForTests?.setFrameOrigin(NSPoint(x: area.maxX - width / 2, y: area.minY + 300))
        strip.dropped()
        try await settled(strip)
        let hid = try #require(strip.frame)
        #expect(abs(hid.minX - (area.maxX - StripModel.sliver)) < 1)
        #expect(abs(hid.minY - (area.minY + 300)) < 1)
        #expect(StripPlace.load()?.edge == .right)
    }

    /// A call takes the strip behind the nearer side and back where it stood after, without keeping that place.
    @Test func aCallTakesTheStripBehindTheEdgeAndBack() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        StripPlace.save(nil)
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }   // behind another app, whatever another test brings forward
        strip.animates = false
        defer { StripPlace.save(nil) }
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .working)]
        try await settled(strip) { strip.isShowing }
        let before = try #require(strip.frame)
        let screen = try #require(NSScreen.screens.first { $0.frame.contains(NSPoint(x: before.midX, y: before.midY)) })
        let others = NSScreen.screens.filter { $0 != screen }.map(\.frame)
        let sides: [StripEdge] = [.left, .right]
        guard sides.contains(where: { StripModel.outer($0, of: screen.frame, among: others) }) else { return }   // a screen stands past both sides on this Mac
        strip.call(true)
        try await settled(strip)
        #expect(strip.place?.edge != nil)
        #expect(try #require(strip.frame) != before)
        #expect(StripPlace.load() == nil)   // the place the person chose stays theirs
        strip.call(false)
        try await settled(strip)
        #expect(strip.place == nil)
        #expect(strip.frame == before)
    }

    /// Two fingers swept over the strip send it off as far as it goes that way, before they lift.
    @Test func aSwipeOverTheStripMovesIt() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        StripPlace.save(nil)
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }   // behind another app, whatever another test brings forward
        strip.animates = false
        defer { StripPlace.save(nil) }
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .working)]
        try await settled(strip) { strip.isShowing }
        func scroll(_ phase: CGScrollPhase, dx: Int32) throws -> NSEvent {
            let e = try #require(
                CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0))
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            return try #require(NSEvent(cgEvent: e))
        }
        let before = strip.frame
        strip.hoverStrip(true)   // the fingers are on it, so is the pointer: its tiles stay, it still goes
        for (phase, dx) in [(CGScrollPhase.began, 20), (.changed, 20)]
            as [(CGScrollPhase, Int32)]
        {
            strip.row.scrollWheel(with: try scroll(phase, dx: dx))
        }
        try await settled(strip)
        #expect(strip.place?.corner == .bottomLeft || strip.place?.corner == .bottomRight)
        #expect(strip.frame != before)
    }

    /// Let go half past a side with the pointer still on it, it doesn't stay there: it springs back whole.
    @Test func aStripLetGoHalfPastASideSpringsBackWhole() async throws {
        let rig = BareApp()
        _ = NSApplication.shared
        StripPlace.save(StripPlace(corner: .bottomLeft, display: nil))
        let strip = AgentStrip(app: rig.app)
        strip.front = { false }
        strip.animates = false
        defer { StripPlace.save(nil) }
        strip.start()
        rig.app.sessions = [session(rig.workspace.id, .working)]
        try await settled(strip) { strip.isShowing }
        let home = try #require(strip.frame), panel = try #require(strip.panel)
        strip.hoverStrip(true)
        panel.setFrameOrigin(NSPoint(x: home.minX - home.width / 4, y: home.minY))   // a quarter past: no tuck
        strip.dropped()
        try await settled(strip)
        #expect(strip.frame == home)
        #expect(strip.place?.edge == nil)
    }

    /// Once `first` holds, until the strip stops moving: its animation's end, not a guess at how long one takes (a loaded
    /// machine runs them late). Gives up after 15 s, a failure there.
    private func settled(_ strip: AgentStrip, after first: () -> Bool = { true }) async throws {
        let end = Date().addingTimeInterval(15)
        try await waitFor(15) { first() }
        var last = strip.frame, still = 0   // the same frame at four looks in a row, 150 ms
        try await waitFor(max(0, end.timeIntervalSinceNow)) {
            if strip.frame == last {
                still += 1
            } else {
                still = 0
                last = strip.frame
            }
            return still >= 4
        }
    }
}
