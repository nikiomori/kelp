import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// A link from another app in a small window of its own: read and closed there, or kept as a tab.

private final class KeySmallWindow: SmallWindow { override var isKeyWindow: Bool { true } }

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BrowserSmallWindow {
        /// The projects show, the browser has one tab, and links from other apps open in a small window.
        private func rig() throws -> (rig: AskRig, tabs: PlaceTabs) {
            let rig = try AskRig()
            rig.place.tabs.pages[0].address = "https://mail.example/"
            rig.app.settings.set(SettingKeys.smallWindow, true)
            rig.app.workbench.see(.chats)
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

        @Test func aLinkIsReadAndClosedWithoutTheTabs() async throws {
            let (rig, tabs) = try rig()
            defer { end(rig) }
            rig.app.workbench.open(fromApp: "about:blank#news")
            let window = try #require(rig.place.small.first)
            #expect(!rig.app.workbench.inPlace && rig.place.tabs == tabs)
            #expect(window.page.view.window === window && window.page.uri == "about:blank#news")
            #expect(try press(13, "ц", in: window))   // ⌘W with a Russian layout
            #expect(try await waitFor { rig.place.small.isEmpty && !window.isVisible })   // the page was asked first
            // Not their addresses: the made-up one goes once its blank page has said where it is.
            #expect(rig.place.tabs.pages.map(\.id) == tabs.pages.map(\.id) && !rig.app.workbench.inPlace)
        }

        /// While its film fills the screen, in a window of WebKit's, ⌘W is still for the small window, not for a tab.
        @Test func aFilmThatFillsTheScreenIsTheSmallWindows() throws {
            final class Screen: NSWindow { override var isKeyWindow: Bool { true } }
            let (rig, _) = try rig()
            defer { end(rig) }
            rig.app.workbench.open(fromApp: "about:blank#film")
            let window = try #require(rig.place.small.first)
            #expect(rig.place.smallWithKeys == nil)
            let screen = Screen(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
            screen.isReleasedWhenClosed = false
            screen.contentView?.addSubview(window.page.web)
            #expect(rig.place.smallWithKeys === window)
        }

        /// The tab is the window's page as it is, and never among the private ones.
        @Test func aSmallWindowsPageBecomesATab() throws {
            let (rig, _) = try rig()
            defer { end(rig) }
            let place = rig.place, home = place.all.current
            place.all.openPrivate()
            rig.app.workbench.open(fromApp: "about:blank#news")
            let window = try #require(place.small.first), page = window.page
            #expect(!page.isPrivate && page.placeBar.add.isHidden && !page.placeBar.keep.isHidden)
            #expect(try press(31, "o", in: window))
            #expect(rig.app.workbench.inPlace && place.all.current == home && place.small.isEmpty)
            #expect(!page.placeBar.add.isHidden && page.placeBar.keep.isHidden && !page.placeBar.isFlat)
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
        @Test func whatASmallWindowOpensGoesToTheTabs() async throws {
            let (rig, tabs) = try rig()
            defer { end(rig) }
            let place = rig.place
            rig.app.workbench.open(fromApp: "http://localhost:1/news")
            let window = try #require(place.small.first)
            #expect(!place.takes(try LinkClick("https://a.example/"), from: window.page))
            #expect(place.takes(try LinkClick("https://a.example/", .command), from: window.page))
            #expect(place.tabs.pages.count == tabs.pages.count + 1 && place.tabs.front == tabs.front)
            #expect(!rig.app.workbench.inPlace && place.small.count == 1)

            window.page.address.stringValue = "mail"
            place.suggest(under: window.page)
            #expect(place.suggestions?.under === window.page)
            // Gone to from the main window while an address is half typed here, it opens there.
            let shown = try #require(place.frontPage)
            place.go("127.0.0.1:9/other")
            #expect(
                shown.address.stringValue == "http://127.0.0.1:9/other" && window.page.address.stringValue == "mail")
            place.suggest(under: window.page)
            place.pick(.visited("127.0.0.1:9/typed", title: ""))
            #expect(window.page.address.stringValue == "http://127.0.0.1:9/typed")

            #expect(place.takes(try LinkClick("https://b.example/", .shift), from: window.page))
            #expect(place.glance == nil && place.tabs[place.tabs.front]?.address == "https://b.example/")
            #expect(rig.app.workbench.inPlace)
            place.close(window.page)   // window.close()
            #expect(try await waitFor { place.small.isEmpty })
        }

        /// What it opens has its logins, whichever space the main window shows.
        @Test func whatASmallWindowOpensStaysInItsSpace() throws {
            let (rig, _) = try rig()
            defer { end(rig) }
            let place = rig.place, home = place.all.current
            rig.app.workbench.open(fromApp: "about:blank#news")
            let window = try #require(place.small.first)
            for shown in ["Work", nil] {
                if let shown { place.all.add(shown) } else { place.all.openPrivate() }
                rig.app.workbench.see(.chats)
                let front = place.all.current, count = place.all.space(home)?.tabs.pages.count ?? 0
                place.follow("https://behind.example/", from: window.page, inFront: false)
                #expect(place.all.space(home)?.tabs.pages.count == count + 1 && place.all.current == front)
                place.open("about:blank#popup", from: window.page)
                #expect(place.all.current == home && place.front?.uri == "about:blank#popup")
                #expect(rig.app.workbench.inPlace)   // and is seen
            }
            rig.app.workbench.see(.chats)
            place.open(private: "about:blank#secret", from: window.page)
            #expect(rig.app.workbench.inPlace && place.all.isPrivate)
        }

        /// The menu's commands are for the window with the keys. What is about the tabs goes to the main one.
        @Test func commandsAreForTheWindowWithTheKeys() throws {
            let (rig, tabs) = try rig()
            defer { end(rig) }
            let place = rig.place, window = KeySmallWindow("http://localhost:1/news", in: place)
            place.small.append(window)
            #expect(rig.app.workbench.focusedContent === window.page && !rig.app.workbench.inPlace)
            place.run("editor.goToLine")
            #expect((window.firstResponder as? NSText)?.delegate === window.page.address)
            #expect(!rig.app.workbench.inPlace && place.tabs == tabs)
            place.run("browser.new")
            #expect(rig.app.workbench.inPlace)
        }
        /// So does Close Tab from the menu: the window goes, and no tab of the main one.
        @Test func closeTabIsForTheWindowWithTheKeys() async throws {
            let (rig, tabs) = try rig()
            defer { end(rig) }
            let place = rig.place
            place.small.append(KeySmallWindow("about:blank#news", in: place))
            place.run("editor.closeTab")
            #expect(try await waitFor { place.small.isEmpty })
            #expect(place.tabs.pages.map(\.id) == tabs.pages.map(\.id) && !rig.app.workbench.inPlace)
        }

        /// Its page is a tab as it is only where the logins are those it has.
        @Test func aSmallWindowsPageNeverTakesOtherLoginsAlong() throws {
            let (rig, _) = try rig()
            defer { end(rig) }
            let place = rig.place, home = place.all.current
            rig.app.workbench.open(fromApp: "about:blank#news")
            let window = try #require(place.small.first)
            place.all.change(home) { $0.ownLogins = true }
            place.keep(window)
            #expect(place.frontPage !== window.page && place.front?.uri == "about:blank#news")
            #expect(place.frontPage?.web.configuration.websiteDataStore.identifier?.uuidString == home)
        }

        /// With the browser turned off, a link opens as a tab beside the agents.
        @Test func noWindowOpensWhileTheBrowserIsOff() async throws {
            let (rig, _) = try rig()
            defer { end(rig) }
            rig.app.extensions.setEnabled("kelp.browser", false)
            defer { rig.app.extensions.setEnabled("kelp.browser", true) }
            #expect(try await waitFor { rig.app.extensions.all.place == nil })
            rig.app.workbench.open(fromApp: "about:blank#news")
            #expect(rig.place.small.isEmpty && !rig.app.workbench.inPlace)
        }
    }
}
