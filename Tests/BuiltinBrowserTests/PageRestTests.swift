import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// Two fingers that go back a page, and pull on or rest on the way: they lead to the user's agent.

extension OneAtATime.ToTheAgent {
    /// How the fingers go, each move after so many seconds, whether letting go shows the chat, and whether the trackpad
    /// told on the way that it would.
    struct Swipe: Sendable, CustomTestStringConvertible {
        let moves: [(TimeInterval, Int32)], goes: Bool, clicks: Bool
        var testDescription: String { moves.map { "\($0) s, \($1)" }.joined(separator: "; ") }
        init(_ moves: [(TimeInterval, Int32)], goes: Bool, clicks: Bool? = nil) {
            (self.moves, self.goes, self.clicks) = (moves, goes, clicks ?? goes)
        }
    }
    /// Pulled on until the ring is full, the swipe ends at the chat, and WebKit hears that it was called off. Anything
    /// else is WebKit's.
    @Test(arguments: [
        // A short one is Back, a long one the chat, and a quick one Back however long.
        Swipe([(0.3, 240)], goes: false), Swipe([(0.3, 240), (0.05, 200)], goes: true),
        Swipe([(0.1, 480)], goes: false), Swipe([(0.1, 480), (0.2, 0)], goes: true),
        // Fingers slip a little as they lift. Pulled back further, they gave up.
        Swipe([(0.3, 440), (0.05, -60)], goes: true), Swipe([(0.3, 440), (0.05, -120)], goes: false, clicks: true),
        // At rest halfway the ring fills by itself, and a tremble doesn't start it over.
        Swipe([(0.1, 160), (0.7, 0)], goes: true), Swipe([(0.1, 160), (0.4, 0)], goes: false),
        Swipe([(0.1, 160), (0.35, 12), (0.4, 0)], goes: true), Swipe([(0.1, 160), (0.35, 150)], goes: true),
        Swipe([(0.1, 160), (0.7, -100)], goes: false, clicks: true),
        // The page is still in its place, or goes on to the next one.
        Swipe([(0.1, 40), (0.7, 0)], goes: false), Swipe([(0.3, -480), (0.7, 0)], goes: false)
    ])
    func pullingOnPastBackShowsTheChat(_ swipe: Swipe) async throws {
        let rig = try await Rig()
        defer { rig.end() }
        let page = rig.page.pull.rest, front = rig.chats.place.tabs.front
        page.begin(in: rig.chats.halves.app, nil)
        for (after, dx) in swipe.moves {
            pass(page, after)
            if dx != 0 { #expect(page.hear(try wheel(.changed, dx)).phase == .changed) }
        }
        #expect(rig.sign.isReady == swipe.goes && page.isFull == swipe.goes)
        for end in [try fingers(4), try wheel(.ended, 0)] {
            let heard = page.hear(end)
            #expect((heard === end) != swipe.goes)
            if swipe.goes { #expect(heard.type == .gesture && !heard.isFingersEnd && state(heard) == 8) }
        }
        #expect(try await waitFor { !rig.sign.isPulled && rig.sign.isHidden })
        #expect(rig.bench.sight == (swipe.goes ? .chats : .web) && rig.chats.place.tabs.front == front)
        #expect(rig.taps.count == (swipe.clicks ? 1 : 0))
    }

    /// The ring fills evenly with the fingers, past the way that is Back's alone.
    @Test func theRingFillsWithTheFingers() async throws {
        let rig = try await Rig()
        defer { rig.end() }
        let page = rig.page.pull.rest
        page.begin(in: rig.chats.halves.app, nil)
        pass(page, 0.3)
        let shares = try ([110, 80, 80, 80, 80] as [Int32]).map { more in
            _ = page.hear(try wheel(.changed, more))
            #expect(rig.sign.isHidden == (page.share == 0))
            return page.share
        }
        #expect(shares == [0, 0.25, 0.5, 0.75, 1] && rig.sign.isReady)
    }

    /// At rest it fills evenly over half a second, after a moment, and by itself with the window's frames.
    @Test(.enabled(if: CGDisplayIsAsleep(CGMainDisplayID()) == 0)) func theRingFillsByTime() async throws {
        let rig = try await Rig()
        defer { rig.end() }
        let page = rig.page.pull.rest
        page.begin(in: rig.chats.halves.app, nil)
        _ = page.hear(try wheel(.changed, 110))
        let shares = [0.1, 0.27, 0.35].map { more in
            pass(page, more)
            return page.share
        }
        #expect(shares[0] == 0 && abs(shares[1] - 0.5) < 0.05 && shares[2] == 1)
        let window = try #require(rig.page.web.window)
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        page.begin(in: rig.chats.halves.app, window)
        _ = page.hear(try wheel(.changed, 110))
        #expect(page.share == 0)
        #expect(try await waitFor { rig.sign.isReady })
        // WebKit lets go of the swipe by itself, or the next one starts: nothing happened.
        _ = page.hear(try wheel(.began, 10))
        #expect(!page.isOn && !rig.sign.isPulled && rig.bench.sight == .web && FingersApp.onFingers == nil)
    }

    /// While the app is busy the fingers' moves wait to be heard, so that time is no rest.
    @Test func aBusyMomentIsNoRest() async throws {
        let rig = try await Rig()
        defer { rig.end() }
        let page = rig.page.pull.rest, now = ProcessInfo.processInfo.systemUptime
        page.begin(in: rig.chats.halves.app, nil, at: now)
        _ = page.hear(try wheel(.changed, 110))
        page.fill(at: now + 2)
        #expect(page.share == 0 && !page.isFull)
    }

    /// A page that goes in the middle of a swipe takes it along.
    @Test func aPageThatClosesEndsIt() async throws {
        let rig = try await Rig()
        defer { rig.end() }
        weak var rest: PageRest?
        do {
            let pull = PagePull()
            rest = pull.rest
            pull.rest.begin(in: rig.chats.halves.app, rig.page.web.window)
            #expect(FingersApp.onFingers != nil)
        }
        #expect(try await waitFor { rest == nil && FingersApp.onFingers == nil && !rig.sign.isPulled })
    }

    /// So long nothing moves, as the app sees it from frame to frame.
    private func pass(_ page: PageRest, _ time: TimeInterval) {
        let from = page.counted
        for step in stride(from: 0.016, through: time, by: 0.016) { page.fill(at: from + step) }
        page.fill(at: from + time)
    }
}

/// What the trackpad tells beside a move of two fingers. `state`: 1 they came, 2 they move, 4 they left.
@MainActor private func fingers(_ state: Int64, _ dx: Int32 = 0, at place: NSPoint? = nil) throws -> NSEvent {
    let made = try #require(CGEvent(source: nil))
    made.type = try #require(CGEventType(rawValue: 29))
    for (field, value) in [(110, 6), (132, state)] as [(UInt32, Int64)] {
        made.setIntegerValueField(try #require(CGEventField(rawValue: field)), value: value)
    }
    made.setDoubleValueField(try #require(CGEventField(rawValue: 118)), value: Double(dx))
    made.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    if let place { made.location = CGPoint(x: place.x, y: (NSScreen.screens.first?.frame.height ?? 0) - place.y) }
    return try #require(NSEvent(cgEvent: made))
}
private func state(_ event: NSEvent) -> Int64? {
    CGEventField(rawValue: 132).flatMap { event.cgEvent?.getIntegerValueField($0) }
}
