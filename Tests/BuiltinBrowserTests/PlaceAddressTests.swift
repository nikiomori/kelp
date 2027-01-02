import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// The address of a page, on its plate in the middle of the bar over it.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct AddressPlate {
        private func page(_ rig: HalvesRig) throws -> (tab: BrowserTab, plate: PlaceAddress) {
            rig.see(.both)
            let place = try #require(rig.bench.place as? BrowserPlace)
            place.restore()
            place.tabs.open("about:blank#tide")
            rig.lay()
            let tab = try #require(place.frontPage)
            return (tab, try #require(tab.plate))
        }

        /// The same with a site in it, which can be given to a chat.
        private func site(_ rig: HalvesRig) async throws -> (tab: BrowserTab, plate: PlaceAddress) {
            let (tab, plate) = try page(rig), url = "https://tide.example/"
            tab.web.loadHTMLString("<p>Tide</p>", baseURL: URL(string: url))
            #expect(try await waitFor { tab.page.url?.absoluteString == url && !tab.web.isLoading })
            rig.window.makeFirstResponder(nil)
            rig.lay()
            return (tab, plate)
        }

        /// In the middle of its page, as wide as the buttons at its sides let it be, beside the chats and alone.
        @Test(arguments: [1180, 1440, 1800, 2056] as [CGFloat], [Sight.both, .web])
        func itStandsInTheMiddleOfItsPage(width: CGFloat, sight: Sight) async throws {
            let rig = try HalvesRig(width: width)
            defer { rig.end() }
            let plate = try await site(rig).plate
            rig.see(sight)
            let bar = try #require(plate.superview), at = plate.frame
            #expect(!plate.isHidden && at.width >= 160 && at.width <= 440 && at.height == TextSize.barCapsule)
            let others = bar.subviews.filter { $0 !== plate && !$0.isHidden && $0.frame.width > 0 }
            #expect(
                others.allSatisfy { !$0.frame.insetBy(dx: 1, dy: 0).intersects(at) }, "\(at) \(others.map(\.frame))")
            #expect(at.width < 440 || abs(at.midX - bar.bounds.midX) <= 1, "\(at) of \(bar.bounds.width)")
        }

        /// While an agent has the page the plate says so, and Take Back there ends it. The page stays where it was.
        @Test(.timeLimit(minutes: 1)) func itSaysWhoHasThePage() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            let (tab, plate) = try await site(rig)
            func place() -> NSRect { tab.web.convert(tab.web.bounds, to: nil) }
            let before = place(), width = plate.frame.width
            tab.hand(to: "s1")
            rig.lay()
            let hold = try #require(plate.hold)
            #expect(hold.words == tab.agentLabel.stringValue && hold.take.title == "Take Back" && hold.hand)
            #expect(place() == before && tab.agentSlotHeight.constant == 0 && plate.frame.width == width)
            #expect(rig.app.extensions.all.chatLines.flatMap { $0("s1") }.isEmpty)   // the chat beside it needn't

            hold.take.go()
            rig.lay()
            #expect(plate.hold == nil && tab.giving.grant == nil && place() == before)
        }

        /// What an agent asks is a line of its own over the page: it waits for the user.
        @Test(.timeLimit(minutes: 1)) func aQuestionIsALineOverThePage() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            let tab = try await site(rig).tab
            tab.hand(to: "s1")
            let asks: [String: JSONValue] = ["text": .string("Sign in"), "session": .string("s1")]
            _ = try await tab.browse(.ask, .object(asks))
            #expect(tab.stripLook().asks && tab.plate?.hold == nil)
            #expect(try await waitFor { tab.agentSlotHeight.animator().constant > 0 })
        }

        /// A click anywhere on the plate goes to the address, which then has all of it, also from an agent's words.
        @Test(.timeLimit(minutes: 1)) func aClickTypesAnAddress() async throws {
            let rig = try HalvesRig()
            defer { rig.end() }
            let (tab, plate) = try await site(rig)
            tab.hand(to: "s1")
            rig.lay()
            let held = tab.address.frame.width
            plate.clicked()
            rig.lay()
            #expect(tab.address.currentEditor() != nil && plate.layer?.borderWidth == Metrics.strokeBold)
            #expect(tab.address.frame.width > held && tab.address.frame.width > plate.frame.width / 2)
            rig.window.makeFirstResponder(nil)
            rig.lay()
            #expect(plate.layer?.borderWidth == 0 && tab.address.frame.width == held)
        }
    }
}
