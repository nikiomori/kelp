import AppKit
import DesignKit
import TestSupport
import Testing
import WorkbenchKit
import os

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// The browser's empty tab: the line in its page, and New Tab as its row in the list.

/// Loose tabs from the top, "+" for an empty one.
private func loose(_ names: String) -> PlaceTabs {
    PlaceTabs(
        pages: names.map {
            .init(id: String($0), address: $0 == "+" ? PlaceTabs.blank : "https://\($0).example/", title: "")
        })
}

/// The empty tab has New Tab's row and no other. One with a name of the user's, or beside another, has its own.
@MainActor @Test func anEmptyTabHasNoRowButNewTab() {
    var tabs = loose("a+b")
    func layout() -> PlaceLayout { PlaceLayout(tabs, width: 240) }
    #expect(layout().frames[.tab("+")] == nil && layout().frames[.tab("a")] != nil)
    #expect(layout().place(of: "+") == layout().frames[.newTab])
    tabs.pages[1].name = "Later"
    #expect(layout().frames[.tab("+")] != nil)
    tabs.pages[1].name = nil
    tabs.split("b", with: "+")
    #expect(layout().frames[.tab("+")] != nil)
}

/// Nothing goes out of the list: a window that a page opened without an address has its row, and so has a second empty
/// tab.
@MainActor @Test func onlyOneEmptyTabIsNewTab() {
    var tabs = loose("a+b")
    tabs.pages.append(.init(id: "second", address: PlaceTabs.blank))
    let frames = PlaceLayout(tabs, width: 240).frames
    #expect(frames[.tab("+")] == nil && frames[.tab("second")] != nil && tabs.new?.id == "+")
    tabs.pages[1].opener = "a"
    #expect(PlaceLayout(tabs, width: 240).frames[.tab("+")] != nil && tabs.new?.id == "second")
}

/// Where the empty tab stands among the others makes no difference to where one dropped between them goes.
@MainActor @Test(arguments: ["+abc", "a+bc", "ab+c", "abc+"]) func aDropPassesTheEmptyTab(names: String) throws {
    let tabs = loose(names), layout = PlaceLayout(tabs, width: 240, lifted: "c")
    for (part, down, want) in [("a", 0.1, "cab"), ("a", 0.9, "acb"), ("b", 0.9, "abc")] {
        let place = try #require(layout.frames[.tab(part)])
        var tabs = tabs
        tabs.move("c", to: layout.spot(at: NSPoint(x: place.midX, y: place.minY + place.height * down)))
        #expect(tabs.pages.map(\.id).filter { $0 != "+" }.joined() == want)
    }
}

/// ⌘1 to ⌘8 count the rows of tabs, and ⌘9 is the last one.
@Test(arguments: [(1, "a"), (2, "b"), (9, "b"), (3, "+")]) func theNumbersPassTheEmptyTab(number: Int, front: String) {
    var tabs = loose("a+b")
    tabs.front = "+"
    tabs.choose(number)
    #expect(tabs.front == front)
}

/// It stays first of the loose ones, where New Tab is, whatever opens after it: the next tab, and those below one, are
/// as the list has them.
@Test func theEmptyTabStaysFirst() {
    var tabs = loose("+ab")
    tabs.open("https://c.example/")
    #expect(tabs.pages.map(\.id).firstIndex(of: "+") == 0 && tabs.pages.count == 4)
    tabs.front = "+"
    tabs.step(1)
    #expect(tabs[tabs.front]?.address == "https://c.example/")
}

/// It isn't picked with the others: nobody sees it among them.
@MainActor @Test func theEmptyTabIsNotPicked() {
    let place = BrowserPlace(AppModel())
    place.tabs = loose("a+b")
    place.tabs.front = "a"
    place.pick("b", range: true)
    #expect(place.picked == ["a", "b"])
    place.picked = []
    place.tabs.front = "+"
    place.pick("b", range: false)
    #expect(place.picked.isEmpty && place.tabs.front == "b")
}

/// As many sites as stand in the width, seven at most.
@Test(arguments: [(640.0, 7), (900, 7), (639, 6), (300, 3), (20, 1)]) func theSitesStandInOneRow(
    width: CGFloat, count: Int
) {
    #expect(PlaceStart.across(width) == count)
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct EmptyTabPage {
        /// The window with an empty tab in front, the keys in its line.
        private func empty(_ others: [String] = []) async throws -> (LineRig, BrowserTab, AddressSuggestions) {
            let rig = try LineRig(sight: .web), place = rig.place
            place.tabs = PlaceTabs(pages: [.init(id: "new", address: PlaceTabs.blank)])
            for address in others { place.tabs.open(address, inFront: false) }
            rig.halves.lay()
            let tab = try #require(place.frontPage)
            place.newTab()
            #expect(typed(in: tab) != nil)   // at once: what is typed next goes there
            return (rig, tab, try #require(tab.emptyLine))
        }
        /// The editor of the line in the tab's page, while it has the keys.
        private func typed(in tab: BrowserTab) -> NSTextView? {
            let editor = tab.view.window?.firstResponder as? NSTextView
            return editor.flatMap { $0.isDescendant(of: tab.ports) ? $0 : nil }
        }
        private func type(_ words: String, in tab: BrowserTab) throws {
            let editor = try #require(typed(in: tab))
            editor.insertText(words, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        }

        /// It has the line in its page: neither the bar nor a card over it has another.
        @Test(.timeLimit(minutes: 1)) func theLineIsInThePage() async throws {
            let (rig, tab, _) = try await empty(), place = rig.place
            defer { rig.end() }
            #expect(tab.placeBar.plate.isHidden && place.command == nil)
            rig.halves.window.makeFirstResponder(nil)
            place.run("editor.goToLine")
            #expect(typed(in: tab) != nil)
            tab.load("http://localhost:1/")
            #expect(try await waitFor(20) { tab.failed != nil && !tab.placeBar.plate.isHidden })
            #expect(tab.emptyLine == nil)
            place.newTab()
            #expect(place.command != nil)
        }

        /// Typing lists what ⌘T would, and Return goes there in the same tab.
        @Test(.timeLimit(minutes: 1)) func typingListsWhatIsFound() async throws {
            let (rig, tab, line) = try await empty(), place = rig.place
            defer { rig.end() }
            #expect(line.rows.isEmpty)
            try type("localhost:1/tide", in: tab)
            #expect(try await waitFor { line.rows.first == .search("localhost:1/tide") })
            #expect(line.rows == place.commandRows("localhost:1/tide"))
            typed(in: tab)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(try await waitFor(20) { tab.failed?.path == "/tide" })
            #expect(place.tabs.pages.count == 1 && place.frontPage === tab)
        }

        /// Return right after the last letter goes by it, though the list hasn't had the time to follow.
        @Test(.timeLimit(minutes: 1)) func returnIsForAllThatIsTyped() async throws {
            let (rig, tab, line) = try await empty()
            defer { rig.end() }
            try type("localhost:1/ti", in: tab)
            #expect(try await waitFor { line.rows.first == .search("localhost:1/ti") })
            try type("localhost:1/tide", in: tab)
            typed(in: tab)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(try await waitFor(20) { tab.failed?.path == "/tide" })
        }

        /// The arrows go through the list and Esc empties the line, which brings the sites back.
        @Test(.timeLimit(minutes: 1)) func itsKeysWork() async throws {
            let (rig, tab, line) = try await empty(), window = rig.halves.window
            defer { rig.end() }
            func press(_ code: UInt16, _ text: String) throws {
                window.sendEvent(
                    try #require(
                        NSEvent.keyEvent(
                            with: .keyDown, location: .zero, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                            context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
                            keyCode: code)))
            }
            try type("tide", in: tab)
            #expect(try await waitFor { line.rows.count > 2 && line.chosen == 0 })
            try press(125, "\u{F701}")
            #expect(try await waitFor { line.chosen == 1 })
            try press(126, "\u{F700}")
            #expect(try await waitFor { line.chosen == 0 })
            try press(53, "\u{1B}")
            #expect(try await waitFor { typed(in: tab)?.string == "" && line.rows.isEmpty })
        }

        /// An open tab that is picked comes in front, and the empty one goes: it was there to get to it.
        @Test(.timeLimit(minutes: 1)) func pickingATabLeavesNoEmptyOne() async throws {
            let (rig, tab, line) = try await empty(["about:blank#tide"]), place = rig.place
            defer { rig.end() }
            let other = try #require(place.tabs.pages.first { $0.id != "new" })
            place.pick(.tab(other), in: tab)
            #expect(place.tabs.pages.map(\.id) == [other.id] && place.tabs.front == other.id)
            #expect(line.rows.isEmpty)
        }

        /// Stopped on its way, it is empty again and has the list back for another try.
        @Test(.timeLimit(minutes: 1)) func aStoppedOneIsEmptyAgain() async throws {
            let asked = OSAllocatedUnfairLock(initialState: false)
            let (server, address) = try await serving(slow: "GET") { _ in
                asked.withLock { $0 = true }
                return ""
            }
            let (rig, tab, line) = try await empty(), place = rig.place
            defer {
                server.cancel()
                rig.end()
            }
            try type(address, in: tab)
            #expect(try await waitFor { !line.rows.isEmpty })
            typed(in: tab)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(try await waitFor(20) { asked.withLock { $0 } })
            #expect(line.leaves && place.tabs.new == nil)
            tab.web.stopLoading()
            #expect(try await waitFor { !line.leaves && place.tabs.new?.id == "new" })
            place.newTab()
            #expect(tab.emptyLine === line && typed(in: tab)?.string == address)   // what was typed is still there
        }

        /// A tab of another space comes in front there, and no empty one stays behind here.
        @Test(.timeLimit(minutes: 1)) func pickingATabElsewhereLeavesNoEmptyOne() async throws {
            let (rig, _, _) = try await empty(["about:blank#tide"]), place = rig.place, home = place.all.current
            defer { rig.end() }
            place.all.add("Work")
            let there = place.all.current, id = place.tabs.open("about:blank#there")
            let other = try #require(place.tabs[id])
            place.all.current = home
            place.tabs.front = "new"
            place.pick(.tab(other), in: place.frontPage)
            #expect(place.all.current == there && place.tabs.front == id)
            #expect(place.all.space(home)?.tabs["new"] == nil)
        }

        /// With its address taken away a page stays, and gets it back: nothing covers it.
        @Test(.timeLimit(minutes: 1), arguments: ["", "about:blank"])
        func aPageIsNotCoveredByTheEmptyOne(address: String) async throws {
            let (rig, tab, _) = try await empty(), url = "https://tide.example/"
            defer { rig.end() }
            tab.web.loadHTMLString("<title>Tide</title>", baseURL: URL(string: url))
            #expect(try await waitFor { tab.page.title == "Tide" && tab.emptyLine == nil })
            tab.address.stringValue = ""
            tab.load(address)
            #expect(tab.emptyLine == nil && !tab.placeBar.plate.isHidden && tab.address.stringValue != "")
        }

        /// The last tab closed leaves an empty one, which has the keys before the window is laid out again.
        @Test(.timeLimit(minutes: 1)) func theOneThatIsLeftHasTheKeys() async throws {
            let (rig, tab, _) = try await empty(), place = rig.place
            defer { rig.end() }
            place.tabs = PlaceTabs(pages: [.init(id: "last", address: "about:blank#last", title: "Last")])
            place.tabs.close("last")
            let left = try #require(place.frontPage)
            #expect(left !== tab && place.tabs.new != nil && typed(in: left) != nil)
        }

        /// New Tab is underlined while the empty tab is in front, and otherwise leads back to it.
        @Test(.timeLimit(minutes: 1)) func newTabIsItsRow() async throws {
            let (rig, _, _) = try await empty(["http://127.0.0.1:9/tide"]), place = rig.place
            defer { rig.end() }
            let side = PlaceSidebar(place)
            side.frame = NSRect(x: 0, y: 0, width: 240, height: 600)
            side.layoutSubtreeIfNeeded()
            #expect(side.newTab.line.look == .solid && side.row("new")?.isHidden == true)
            place.tabs.front = try #require(place.tabs.pages.first { $0.id != "new" }).id
            side.update()
            side.layoutSubtreeIfNeeded()
            #expect(side.newTab.line.look == .none)
            side.newTab.onClick?()
            #expect(place.tabs.front == "new" && place.tabs.pages.count == 2 && place.command == nil)
        }

        /// A private one leads to pages alone, as it says.
        @Test(.timeLimit(minutes: 1)) func aPrivateOneListsNoChats() async throws {
            let (rig, _, _) = try await empty(), place = rig.place
            defer { rig.end() }
            place.newPrivateTab()
            rig.halves.lay()
            let tab = try #require(place.frontPage), line = try #require(tab.emptyLine)
            #expect(tab.isPrivate)
            place.newTab()
            #expect(typed(in: tab) != nil)
            try type("tide", in: tab)   // a chat is called "Share a tide"
            #expect(try await waitFor { line.rows.contains(.search("tide")) })
            #expect(!line.rows.contains(where: \.isChat) && place.commandRows("tide").contains(where: \.isChat))
        }
    }
}
