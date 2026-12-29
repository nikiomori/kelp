import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// Two fingers that go back a page, and rest on the way: they lead to the user's agent.

extension OneAtATime.ToTheAgent {
    /// How the fingers go, how long they rest, how they go on, and whether letting go shows the chat.
    struct Hold: Sendable, CustomTestStringConvertible {
        let moves: [Int32], rest: TimeInterval, then: [Int32], goes: Bool
        var testDescription: String { "\(moves), \(rest) s, \(then)" }
        init(_ moves: [Int32], _ rest: TimeInterval, _ then: [Int32] = [], goes: Bool) {
            (self.moves, self.rest, self.then, self.goes) = (moves, rest, then, goes)
        }
    }
    /// Held still long enough, the swipe ends at the chat, and WebKit hears that it was called off. Anything else is
    /// WebKit's: moved on or back, let go sooner, a page still in its place, the way on to the next page.
    @Test(arguments: [
        Hold([100, 100], 0.7, goes: true), Hold([100, 100], 0.4, goes: false), Hold([40], 0.7, goes: false),
        Hold([-100, -100], 0.7, goes: false), Hold([100, 100], 0.7, [60], goes: false),
        Hold([100, 100], 0.7, [-180], goes: false), Hold([100, 100], 0.7, [12, 8], goes: true),
        Hold([100, 3, -2, 3], 0.7, goes: true)
    ])
    func restingOnTheWayBackShowsTheChat(_ hold: Hold) async throws {
        let rig = try await Rig()
        defer { rig.end() }
        let page = rig.page.pull.rest, front = rig.chats.place.tabs.front
        page.begin(in: rig.chats.halves.app, nil)
        for dx in hold.moves { #expect(page.hear(try wheel(.changed, dx)).phase == .changed) }
        #expect(rig.sign.isHidden)   // a swipe that goes on shows nothing
        rest(page, for: hold.rest)
        for dx in hold.then { _ = page.hear(try wheel(.changed, dx)) }
        #expect(rig.sign.isReady == hold.goes && page.isFull == hold.goes)
        for end in [try fingers(4), try wheel(.ended, 0)] {
            let heard = page.hear(end)
            #expect((heard === end) != hold.goes)
            if hold.goes { #expect(heard.type == .gesture && !heard.isFingersEnd && state(heard) == 8) }
        }
        #expect(try await waitFor { !rig.sign.isPulled && rig.sign.isHidden })
        #expect(rig.bench.sight == (hold.goes ? .chats : .web) && rig.chats.place.tabs.front == front)
        #expect(rig.taps.count == (hold.rest > Motion.hold && hold.moves[0] == 100 ? 1 : 0))
    }

    /// The ring fills evenly over half a second, once they rested a moment, and by itself with the window's frames.
    @Test(.enabled(if: CGDisplayIsAsleep(CGMainDisplayID()) == 0)) func theRingFillsByTime() async throws {
        let rig = try await Rig()
        defer { rig.end() }
        let page = rig.page.pull.rest
        page.begin(in: rig.chats.halves.app, nil)
        _ = page.hear(try wheel(.changed, 200))
        let shares = [0.1, 0.27, 0.35].map { more in
            rest(page, for: more)
            return page.share
        }
        #expect(shares[0] == 0 && abs(shares[1] - 0.5) < 0.05 && shares[2] == 1)
        let window = try #require(rig.page.web.window)
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        page.begin(in: rig.chats.halves.app, window)
        _ = page.hear(try wheel(.changed, 200))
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
        _ = page.hear(try wheel(.changed, 200))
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

    /// The fingers rest, as the app sees it from frame to frame.
    private func rest(_ page: PageRest, for time: TimeInterval) {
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
