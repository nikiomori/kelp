import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// A link from another app in a small window of its own: read and closed there, or kept as a tab.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BrowserSmallWindow {
        /// The projects show, the browser has one tab, and links from other apps open in a small window.
        private func rig() throws -> (rig: AskRig, tabs: PlaceTabs) {
            let rig = try AskRig()
            rig.place.tabs.pages[0].address = "https://mail.example/"
            rig.app.settings.set(SettingKeys.smallWindow, true)
            rig.app.workbench.leavePlace()
            return (rig, rig.place.tabs)
        }
        private func end(_ rig: AskRig) {
            rig.app.settings.set(SettingKeys.smallWindow, false)
            rig.place.small.forEach(rig.place.close)
            rig.window.orderOut(nil)
        }
        private func press(_ code: UInt16, _ letter: String, in window: NSWindow) throws -> Bool {
            window.performKeyEquivalent(
                with: try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: letter,
                        charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)))
        }

        @Test func aLinkIsReadAndClosedWithoutTheTabs() throws {
            let (rig, tabs) = try rig()
            defer { end(rig) }
            rig.app.workbench.open(fromApp: "about:blank#news")
            let window = try #require(rig.place.small.first)
            #expect(!rig.app.workbench.inPlace && rig.place.tabs == tabs)
            #expect(window.page.view.window === window && window.page.uri == "about:blank#news")
            #expect(try press(13, "ц", in: window))   // ⌘W with a Russian layout
            #expect(rig.place.small.isEmpty && !window.isVisible)
            #expect(rig.place.tabs == tabs && !rig.app.workbench.inPlace)
        }

        /// The tab is the window's page as it is, and never among the private ones.
        @Test func aSmallWindowsPageBecomesATab() throws {
            let (rig, _) = try rig()
            defer { end(rig) }
            let place = rig.place, home = place.all.current
            place.all.openPrivate()
            rig.app.workbench.open(fromApp: "about:blank#news")
            let window = try #require(place.small.first), page = window.page
            #expect(!page.isPrivate)
            #expect(try press(31, "o", in: window))
            #expect(rig.app.workbench.inPlace && place.all.current == home && place.small.isEmpty)
            #expect(place.frontPage === page && place.tabs[place.tabs.front]?.address == "about:blank#news")
            #expect(page.view.window === rig.window)
        }

        @Test func aSiteWithASpaceOpensThere() throws {
            let (rig, _) = try rig()
            defer { end(rig) }
            let place = rig.place
            place.all.add("Work")
            place.all.rule("https://github.com", to: place.all.current)
            place.all.current = place.all.spaces[0].id
            rig.app.workbench.open(fromApp: "https://github.com/kelp")
            #expect(place.small.isEmpty && rig.app.workbench.inPlace && place.all.current == place.all.spaces[1].id)
        }

        /// ⌘-click opens a tab behind and leaves the user reading; ⇧-click shows it, in the main window. An address
        /// typed goes to the window's own page.
        @Test func whatASmallWindowOpensGoesToTheTabs() throws {
            let (rig, tabs) = try rig()
            defer { end(rig) }
            let place = rig.place
            rig.app.workbench.open(fromApp: "about:blank#news")
            let window = try #require(place.small.first)
            #expect(!place.takes(try LinkClick("https://a.example/"), from: window.page))
            #expect(place.takes(try LinkClick("https://a.example/", .command), from: window.page))
            #expect(place.tabs.pages.count == tabs.pages.count + 1 && place.tabs.front == tabs.front)
            #expect(!rig.app.workbench.inPlace && place.small.count == 1)

            window.page.address.stringValue = "mail"
            place.suggest(under: window.page)
            #expect(place.suggestions?.under === window.page)
            place.go("about:blank#typed")
            #expect(
                window.page.start == "about:blank#news" && place.tabs[tabs.front]?.address == "https://mail.example/")

            #expect(place.takes(try LinkClick("https://b.example/", .shift), from: window.page))
            #expect(place.glance == nil && place.tabs[place.tabs.front]?.address == "https://b.example/")
            #expect(rig.app.workbench.inPlace)
            place.close(window.page)   // window.close()
            #expect(place.small.isEmpty)
        }
    }
}
