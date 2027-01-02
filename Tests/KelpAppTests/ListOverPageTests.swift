import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The chats' list over a page: where the window is too narrow for both, and when it goes again.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct ListOverPage {
        /// ⌘S and the button always show the list: beside the page where there is room, else over it, until they are
        /// pressed again. Also one that is put away.
        @Test(
            arguments: [(Sight.both, 700, true), (.web, 700, false), (.web, 500, true)], [false, true])
        func theButtonAlwaysBringsTheList(window: (sight: Sight, width: CGFloat, over: Bool), away: Bool) async throws {
            let rig = try HalvesRig(width: 1100), main = rig.main
            defer { rig.end() }
            if away {
                rig.app.settings.apply([SettingKeys.sidebarAutoHide.key: true])
                #expect(try await waitFor { main.left.autoHide && !main.isSliding })
            }
            rig.see(window.sight)
            rig.window.setContentSize(NSSize(width: window.width, height: 900))
            rig.lay()
            #expect(rig.window.frame.width == window.width)
            let page = rig.page
            main.toggleSidebarPanel()
            #expect(try await waitFor { window.over ? main.peeking === main.left : main.sidebarShown })
            rig.lay()
            guard window.over else { return }
            #expect(rig.page == page && main.left.autoHide == away && !main.halves.isHeld)
            main.toggleSidebarPanel()
            rig.lay()
            #expect(main.peeking == nil && rig.page == page)
        }

        /// The keys don't stay in a list that goes.
        @Test func theKeysLeaveAListThatGoes() throws {
            let rig = try HalvesRig(width: 1100), main = rig.main
            defer { rig.end() }
            rig.see(.web)
            main.peek(main.left)
            rig.window.makeFirstResponder(main.sidebar.outline)
            main.endPeek()
            #expect(main.dock.isOut && (rig.window.firstResponder as? NSView)?.isDescendant(of: main.dock) != true)
        }

        /// The list goes also when the pointer leaves the window, but not for a step past the edge it is on.
        @Test func theListGoesOnceThePointerLeavesTheWindow() throws {
            let rig = try HalvesRig(width: 1100), main = rig.main
            defer { rig.end() }
            rig.see(.web)
            main.peek(main.left)
            main.peekedAt = .distantPast
            for (place, stays) in [((100, 400), true), ((-20, 400), true), ((100, -60), false)] as [((Int, Int), Bool)]
            {
                main.pointerMoved(to: NSPoint(x: place.0, y: place.1))
                #expect((main.peeking === main.left) == stays, "\(place)")
            }
        }

        /// Resting on the button brings a list that was put away too.
        @Test func theButtonBringsAListPutAway() async throws {
            let rig = try HalvesRig(width: 1100), main = rig.main
            defer { rig.end() }
            rig.app.settings.apply([SettingKeys.sidebarAutoHide.key: true])
            #expect(try await waitFor { main.left.autoHide && !main.isSliding })
            rig.lay()
            rig.hand.point(main.sidebarToggle.spot())
            #expect(try await waitFor { main.peeking === main.left })
        }
    }
}
