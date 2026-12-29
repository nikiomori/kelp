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

// Two fingers to the right on a tab's first page, and Back there: the way to the user's agent.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct ToTheAgent {
        /// A page alone in the window, with the first chat used before it.
        @MainActor struct Rig {
            let chats: ChatPagesRig, page: BrowserTab, taps = Taps()
            var bench: Workbench { chats.bench }
            var tab: AgentTab { chats.halves.main.agentTab }
            var sign: PullSign { tab.sign }

            init(_ sight: Sight = .web, load: ((BrowserTab) async throws -> Void)? = nil) async throws {
                let chats = try ChatPagesRig()
                (self.chats, page) = (chats, try #require(chats.place.frontPage))
                chats.bench.focus(session: "s1")
                #expect(try await waitFor { chats.bench.lastSession == "s1" })
                chats.halves.see(sight)
                let page = page
                if let load {
                    try await load(page)
                } else {
                    page.web.loadHTMLString("<title>First</title>words", baseURL: URL(string: "https://a.example/"))
                    #expect(try await waitFor(40) { page.page.title == "First" && !page.web.isLoading })
                }
                let tab = tab
                #expect(try await waitFor { tab.isHidden == (sight != .web) })
                tab.sign.haptics = taps
                rested()
            }
            func end() { chats.end() }
            /// As long after the user came to the page as it takes.
            func rested() { page.pull.arrive(at: ProcessInfo.processInfo.systemUptime - Motion.hold - 0.01) }
            /// WebKit's word that the page had no use for a move of two fingers.
            func swipe(_ steps: [(NSEvent.Phase, Int32)], up: Int32 = 0, coasts: Bool = false) throws {
                for (phase, dx) in steps {
                    page.webView(page.web, didNotHandleWheelEvent: try wheel(phase, dx, up: up, coasts: coasts))
                }
            }
        }

        /// Far enough, letting go shows the chat; sooner, or pulled back, nothing happened. The trackpad clicks once.
        @Test(
            arguments: [
                ([(.began, 20), (.changed, 200)], false, false), ([(.began, 20), (.changed, 310)], true, true),
                ([(.began, 20), (.changed, 310), (.changed, -20)], true, true),
                ([(.began, 20), (.changed, 310), (.changed, -200)], false, true),
                ([(.began, 20), (.changed, 310), (.changed, -200), (.changed, 200)], true, true)
            ] as [([(NSEvent.Phase, Int32)], Bool, Bool)])
        func pulledFarEnoughItShowsTheChat(steps: [(NSEvent.Phase, Int32)], goes: Bool, taps: Bool) async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let front = rig.chats.place.tabs.front
            #expect(rig.sign.isHidden)
            try rig.swipe(steps)
            #expect(rig.sign.isPulled && rig.sign.isReady == goes && rig.taps.count == (taps ? 1 : 0))
            #expect(rig.bench.sight == .web && !rig.sign.isHidden)
            #expect((rig.sign.shown.label == 1) == goes && (rig.sign.body.width > rig.sign.body.height + 40) == goes)
            // What is under it stays the page's.
            #expect(rig.chats.halves.hand.hit(rig.sign.convert(rig.sign.body, to: nil).spot) !== rig.sign)
            try rig.swipe([(.ended, 0)])
            #expect(rig.bench.sight == (goes ? .chats : .web) && rig.sign.isHidden && !rig.sign.isPulled)
            #expect(rig.chats.place.tabs.front == front)   // the page's tab stays open
            if goes { #expect(try await waitFor { rig.bench.lastSession == "s1" }) }
        }

        /// It comes out slower than the fingers go, and slower the further out it is, while its ring fills evenly.
        @Test func itGoesSlowerThanTheFingers() {
            let outs = ([0, 50, 150, 300] as [CGFloat]).map { PullSign.Stand(travel: $0).part }
            let steps = zip(zip(outs, outs.dropFirst()).map { $1 - $0 }, [1, 2, 3]).map { $0 / $1 }
            #expect(steps[0] > steps[1] && steps[1] > steps[2] && steps[2] > 0)
            #expect(([0, 160, 320, 500] as [CGFloat]).map { PullSign.Stand(travel: $0).share } == [0, 0.5, 1, 1])
            var one = PullSign.Stand()
            let next = PullSign.Stand(travel: 330, label: 1)
            for _ in 0..<40 { one = one.toward(next, by: 0.4) }
            #expect(one.isNear(next))
        }

        /// In a window on screen it comes out with the fingers, from hidden, and springs back once they let go.
        @Test(.enabled(if: CGDisplayIsAsleep(CGMainDisplayID()) == 0), arguments: [PullSign.Side.left, .right])
        func itComesOutOnScreen(side: PullSign.Side) async throws {
            let sign = PullSign(side), window = NSWindow()
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(sign)
            Motion.pinned = false
            window.orderFront(nil)
            defer {
                window.orderOut(nil)
                Motion.pinned = nil
            }
            sign.pull(by: 160)
            #expect(try await waitFor { !sign.isHidden && sign.shown.travel == 160 })
            sign.letGo()
            #expect(try await waitFor { sign.isHidden })
        }

        /// The logo leaves from where it stands and never goes back on the way out, with its name neither.
        @Test func theLogoGoesOneWay() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let logo = try #require(rig.tab.subviews.compactMap { $0 as? NSImageView }.first)
            let icon = try #require(rig.sign.subviews.compactMap { $0 as? NSImageView }.first)
            var places = [logo.convert(logo.bounds, to: nil).midX]
            #expect(!logo.isHidden)
            for travel in [1, 60, 200, 319, 330] as [CGFloat] {
                rig.tab.pull(by: travel)
                places.append(icon.convert(icon.bounds, to: nil).midX)
                #expect(logo.isHidden)
            }
            #expect(abs(places[1] - places[0]) < 1 && places == places.sorted())
            rig.sign.pull(by: 0)
            rig.sign.letGo()
            #expect(!logo.isHidden)
        }

        /// With less motion it stands in its place from the start, and only the ring goes.
        @Test func withLessMotionItStaysInItsPlace() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            Motion.pinned = true
            rig.tab.pull(by: 30)
            let place = rig.sign.body
            rig.tab.pull(by: 300)
            #expect(rig.sign.body == place && place.width > 0 && rig.tab.alphaValue == 0)
            rig.tab.pull(by: 0)
            rig.sign.letGo()
            #expect(rig.tab.alphaValue == 1)
        }

        /// A run of swipes ends at the first page: the next one counts after half a second there.
        @Test func aRunOfSwipesStopsThere() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let far: [(NSEvent.Phase, Int32)] = [(.began, 20), (.changed, 400), (.ended, 0)]
            rig.page.pull.arrive()
            try rig.swipe(far)
            #expect(rig.bench.sight == .web && !rig.sign.isPulled)
            // The one that stopped keeps the next from counting too.
            rig.page.pull.arrive(at: 0)
            try rig.swipe([(.began, -20), (.changed, -40), (.ended, 0)])
            try rig.swipe(far)
            #expect(rig.bench.sight == .web && rig.taps.count == 0)
            rig.rested()
            try rig.swipe(far)
            #expect(rig.bench.sight == .chats)
        }

        /// Once it goes, the gesture is taken before it gets to the page, but for its end.
        @Test func thePageStaysStill() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            try rig.swipe([(.began, 20)])
            NSApp.sendEvent(try wheel(.changed, 300))
            #expect(rig.sign.isPulled && rig.page.pull.travel == 320)
            let app = rig.chats.halves.app, more = try wheel(.changed, 10), coast = try wheel(.changed, 9, coasts: true)
            #expect(rig.page.pull.takes(more, in: app) && rig.sign.isReady && !rig.page.pull.takes(coast, in: app))
            NSApp.sendEvent(try wheel(.ended, 0))
            #expect(rig.bench.sight == .chats && rig.page.pull.travel == nil)
            rig.chats.halves.see(.web)
            NSApp.sendEvent(try wheel(.changed, 310))
            #expect(!rig.sign.isPulled)
        }

        /// Only two fingers set off to the right pull it: not up or down, not what a swipe before left coasting.
        @Test func otherMovesLeaveIt() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            for (first, up) in [(-20, 0), (20, 40), (0, 0)] as [(Int32, Int32)] {
                rig.rested()
                try rig.swipe([(.began, first)], up: up)
                try rig.swipe([(.changed, 400), (.ended, 0)])
                #expect(!rig.sign.isPulled && rig.bench.sight == .web, "\(first) \(up)")
            }
            rig.rested()
            try rig.swipe([(.began, 20), (.changed, 400)], coasts: true)
            try rig.swipe([(.changed, 400)])   // its start was the page's
            #expect(!rig.sign.isPulled)
            rig.rested()
            try rig.swipe([(.changed, 30)], coasts: true)
            #expect(rig.page.pull.hasRested())   // the fingers are up by then
        }

        /// While Back has a page to go to, there is only Back; and no swipe where the agent's tab doesn't stand. Where
        /// only ‹ has one, the page that opened this, two fingers are free to pull.
        @Test(arguments: ["back", "opener", "beside", "small"]) func backComesFirst(how: String) async throws {
            let (server, address) = try await serving { asked in
                let title = asked.contains("GET /two") ? "Two" : "One"
                return "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<title>\(title)</title>"
            }
            defer { server.cancel() }
            let rig = try await Rig(how == "beside" ? .both : .web) { page async throws in
                page.load(address)
                #expect(try await waitFor(40) { page.page.title == "One" && !page.web.isLoading })
                guard how == "back" else { return }
                page.load(address + "/two")
                #expect(try await waitFor(40) { page.page.title == "Two" && page.web.canGoBack })
            }
            defer { rig.end() }
            var page = rig.page
            if how == "opener" {
                page = try #require(rig.chats.place.open(address + "/two", from: rig.page))
            } else if how == "small" {
                rig.chats.halves.app.settings.apply([SettingKeys.smallWindow.key: true])
                #expect(rig.chats.place.openAlone(address))
                page = try #require(rig.chats.place.small.first?.page)
            }
            defer { rig.chats.place.small.forEach(rig.chats.place.close) }
            defer { rig.chats.halves.app.settings.apply([SettingKeys.smallWindow.key: false]) }
            page.pull.arrive(at: 0)
            #expect(!page.leadsToAgent)
            for (phase, dx) in [(.began, 20), (.changed, 400), (.ended, 0)] as [(NSEvent.Phase, Int32)] {
                page.webView(page.web, didNotHandleWheelEvent: try wheel(phase, dx))
            }
            #expect(rig.bench.sight == (["beside": .both, "opener": .chats][how] ?? .web) && !rig.sign.isPulled)

            guard how == "back" else { return }
            #expect(page.back.isEnabled && page.web.allowsBackForwardNavigationGestures)
            page.goBack()
            #expect(try await waitFor(40) { page.page.title == "One" && !page.canGoBack && !page.web.isLoading })
            #expect(rig.bench.sight == .web)
            #expect(page.web.canGoForward && page.web.allowsBackForwardNavigationGestures)   // for the way on to "Two"
            page.goBack()   // at once: the run of presses stops at the first page
            #expect(rig.bench.sight == .web)
        }

        /// ‹ and ⌘[ on the first page go to the chat after half a second there, and ‹ says that it leads somewhere.
        @Test func backGoesToTheAgent() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            #expect(rig.page.back.isEnabled)
            rig.page.pull.arrive()
            rig.chats.place.run("view.previousPane")
            #expect(rig.bench.sight == .web)
            rig.rested()
            rig.chats.place.run("view.previousPane")
            #expect(rig.bench.sight == .chats)
            rig.chats.halves.see(.both)
            #expect(try await waitFor { !rig.page.back.isEnabled })   // the chat is beside it
            rig.chats.halves.see(.web)
            #expect(try await waitFor { rig.page.back.isEnabled })
        }

        /// The page's own swipe between pages is off only where it has nowhere to go: WebKit on macOS 27.0 tells nobody
        /// about a move that it might take itself.
        @Test(.timeLimit(minutes: 1)) func thePagesOwnSwipeStays() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            let web = rig.page.web
            #expect(!web.allowsBackForwardNavigationGestures)
            rig.chats.halves.see(.both)
            #expect(try await waitFor { web.allowsBackForwardNavigationGestures })   // the chat is beside it
            rig.chats.halves.see(.web)
            #expect(try await waitFor { !web.allowsBackForwardNavigationGestures })
        }

        /// WebKit itself says so: for a plain page, but not where a part of it scrolls sideways.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func theRealPageTells(wide: Bool) async throws {
            let part =
                "<div id=a style='height:600px;overflow-x:scroll'><p style='width:9000px;height:400px'>wide</div>"
            let rig = try await Rig { page async throws in
                let body = wide ? part + "<script>a.scrollLeft = 4000</script>" : "words"
                page.web.loadHTMLString(
                    "<title>First</title><body style='margin:0;height:3000px'>" + body,
                    baseURL: URL(string: "https://a.example/"))
                #expect(try await waitFor(40) { page.page.title == "First" && !page.web.isLoading })
            }
            defer { rig.end() }
            let web = rig.page.web, middle = web.convert(NSPoint(x: 300, y: 300), to: nil)
            var step = 0
            /// Two fingers over the page, again each second: WebKit takes the first ones wrongly on a slow Mac. They
            /// rest between: for 0.1 s after a move WebKit gives the next one to the same part of the page.
            func swipe(_ dx: Int32, _ dy: Int32) async throws {
                defer { step += 1 }
                guard step.isMultiple(of: 10) else { return }
                func send(_ phase: NSEvent.Phase, _ dx: Int32, _ dy: Int32) throws -> NSEvent {
                    let at = web.window?.convertPoint(toScreen: middle)
                    let event = try wheel(phase, dx, up: dy, at: at)
                    web.scrollWheel(with: event)
                    return event
                }
                if wide { _ = try await web.evaluateJavaScript("a.scrollLeft = 4000") }
                guard step.isMultiple(of: 20) else {
                    _ = rig.page.pull.takes(try send(.ended, 0, 0), in: rig.chats.halves.app)
                    return
                }
                rig.rested()
                _ = try send(.began, dx.signum() * 12, dy.signum() * 12)
                if wide || dy != 0 { _ = try send(.changed, dx, dy) }
            }
            // Until it knows what of the page scrolls, it says that the page had no use for anything.
            let scrolls = try await waitFor(40) {
                try await swipe(0, -100)
                return try await web.evaluateJavaScript("scrollY + (globalThis.a?.scrollTop ?? 0)") as? Int ?? 0 > 0
            }
            step = 10
            let told = try await waitFor(40) {
                try await swipe(200, 0)
                guard wide else { return rig.sign.isPulled }
                let left = try await web.evaluateJavaScript("a.scrollLeft") as? Int ?? 4000
                return left < 4000 && !rig.sign.isPulled
            }
            let heard = !rig.page.pull.hasRested(), edges = web.value(forKey: "rubberBandingEnabled") as? UInt
            #expect(
                scrolls && told,
                """
                WebKit's word \(heard ? "came" : "never came"), bouncing edges \(edges ?? 0), leads to the agent: \
                \(rig.page.leadsToAgent), pulled \(rig.page.pull.travel ?? -1), \
                \(ProcessInfo.processInfo.operatingSystemVersionString)
                """)
        }
    }
}

/// A move of two fingers on a trackpad. A page glides on as fast as the moves followed each other by their `time`.
@MainActor func wheel(
    _ phase: NSEvent.Phase, _ dx: Int32, up dy: Int32 = 0, coasts: Bool = false, at place: NSPoint? = nil,
    time: UInt64 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
) throws -> NSEvent {
    let made = try #require(
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
    let codes: [NSEvent.Phase.RawValue: Int64] = [
        NSEvent.Phase.began.rawValue: 1, NSEvent.Phase.changed.rawValue: 2, NSEvent.Phase.ended.rawValue: 4,
        NSEvent.Phase.mayBegin.rawValue: 128
    ]
    made.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    made.setIntegerValueField(
        coasts ? .scrollWheelEventMomentumPhase : .scrollWheelEventScrollPhase, value: codes[phase.rawValue] ?? 0)
    made.timestamp = time
    if let place { made.location = CGPoint(x: place.x, y: (NSScreen.screens.first?.frame.height ?? 0) - place.y) }
    return try #require(NSEvent(cgEvent: made))
}
