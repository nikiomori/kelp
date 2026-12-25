import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import BuiltinFiles
@testable import KelpApp
@testable import KelpKit

// What comes in sight, and who has the keys, when something is opened, closed or left with a web page beside the chats.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BetweenTheHalves {
        private func chatsHoldKeys(_ rig: HalvesRig) -> Bool {
            (rig.window.firstResponder as? NSView)?.isDescendant(of: rig.main.editors.view) == true
        }
        /// What is queued on the main thread has run then.
        private func turn() async { await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } } }

        /// A window with a chat in front, and the keys in the page.
        private func onThePage(_ sight: Sight) async throws -> (rig: HalvesRig, place: BrowserPlace, area: EditorArea) {
            let rig = try HalvesRig(), area = try #require(rig.main.editors.current)
            area.open(TabURI.session("s1"))
            #expect(try await waitFor { chatsHoldKeys(rig) })
            rig.see(sight)
            rig.bench.showWeb()
            let place = try #require(rig.bench.place as? BrowserPlace)
            place.restore()
            rig.window.makeFirstResponder(place.frontPage?.web)
            await turn()
            #expect(rig.main.webHoldsKeys && rig.bench.placeInFront)
            return (rig, place, area)
        }
        private func end(_ rig: HalvesRig) {
            rig.see(.chats)
            rig.end()
        }

        /// What the user opens in the browser comes in sight, also with only the chats there and no page made yet.
        @Test(arguments: [
            "link", "pinned page", "other Mac", "new tab", "private tab", "history", "closed tab", "floating video"
        ])
        func whatIsOpenedInTheBrowserComesInSight(what: String) throws {
            let rig = try HalvesRig(), place = BrowserPlace.made(rig.app), address = "http://localhost:9/"
            defer { end(rig) }
            place.restore()
            #expect(place.tabs.pages.map(\.address) == [PlaceTabs.blank] && place.frontPage == nil)
            switch what {
            case "link": rig.bench.open(fromApp: address)
            case "pinned page":
                place.tabs.pages[0].address = "http://localhost:9/away"
                place.tabs.pages[0].pinnedAt = address
                place.goHome(place.tabs.pages[0].id)
            case "other Mac": place.opens(address)
            case "new tab": place.newTab()
            case "private tab": place.newPrivateTab()
            case "history": place.showCommand(.history)
            case "floating video":   // the button of its window that goes back to the page
                rig.see(.both)
                place.tabs.open(address)
                let page = try #require(place.frontPage)
                place.tabs.open("http://localhost:9/away")
                rig.see(.chats)
                page.webViewMayReturnToInline(page.web)
            default:
                place.tabs.open(address)
                place.tabs.front.map { place.tabs.close($0) }
                place.reopen()
            }
            #expect(rig.bench.sight == .both && rig.bench.placeInFront)
            switch what {
            case "new tab", "history": #expect(place.command?.isVisible == true)
            case "private tab": #expect(place.all.isPrivate && place.frontPage != nil)
            default: #expect(place.frontPage?.address.stringValue == address)
            }
        }

        /// While the page has the keys, a new file doesn't take the number of one already open, and a file saved under
        /// a name takes the place of its tab.
        @Test(arguments: [Sight.both, .web]) func filesWithoutANameKeepTheirTabs(sight: Sight) async throws {
            let (rig, _, area) = try await onThePage(sight), saved = "file:///tmp/named.txt"
            defer { end(rig) }
            let tab = area.layout.add("untitled:1")
            #expect(UntitledTab.next(rig.app) == "untitled:2")
            rig.bench.replace("untitled:1", with: saved)
            #expect(area.layout.tab(uri: saved)?.id == tab.id && area.layout.tab(uri: "untitled:1") == nil)
            #expect(rig.bench.sight == sight)
        }

        /// A file can be dropped on the row of the chat beside the page, whose agent then gets its path.
        @Test func aFileDropsOnTheRowOfTheChatInSight() async throws {
            let (rig, _, _) = try await onThePage(.both), list = rig.main.sidebar, rows = list.outline
            defer { end(rig) }
            func row() -> Int? { (0..<rows.numberOfRows).first { list.agent(atRow: $0) == "s1" } }
            #expect(try await waitFor { row() != nil })
            let place = rows.rect(ofRow: try #require(row()))
            let drag = FileDrag(at: rows.convert(NSPoint(x: place.midX, y: place.midY), to: nil))
            #expect(list.outlineView(rows, validateDrop: drag, proposedItem: nil, proposedChildIndex: 0) == .copy)
        }

        /// With only the page in sight, nothing gives the keys to the chats behind it: what is typed would go to an
        /// agent nobody sees.
        @Test(arguments: [false, true]) func nothingUnseenGetsTheKeys(closes: Bool) async throws {
            let (rig, _, area) = try await onThePage(.web), tab = try #require(area.layout.focusedGroup?.selectedTab)
            defer { end(rig) }
            #expect(rig.bench.sight == .web)
            if closes { area.drop(tab.id) } else { area.focusSelected() }
            await turn()
            #expect(rig.main.webHoldsKeys && !chatsHoldKeys(rig))
        }

        /// A tab that closes by itself (its command ended) leaves the keys with the page beside it.
        @Test func aTabThatClosesLeavesThePageItsKeys() async throws {
            let (rig, _, area) = try await onThePage(.both), tab = try #require(area.layout.focusedGroup?.selectedTab)
            defer { end(rig) }
            area.drop(tab.id)
            await turn()
            #expect(rig.main.webHoldsKeys && rig.bench.placeInFront)
        }

        /// What opens without asking for the keys (a run's output) comes in sight and leaves them with the page.
        @Test(arguments: [Sight.both, .web]) func whatOpensBesideLeavesThePageItsKeys(sight: Sight) async throws {
            let (rig, _, area) = try await onThePage(sight)
            defer { end(rig) }
            let other = NSTemporaryDirectory() + "between-halves-2.txt"
            try "Another".write(toFile: other, atomically: true, encoding: .utf8)
            rig.bench.open(TabURI.file(other), split: .down, focus: false)
            rig.lay()
            await turn()
            #expect(area.layout.tab(uri: TabURI.file(other)) != nil)
            #expect(rig.bench.sight == .both && rig.bench.placeInFront && rig.main.webHoldsKeys)
        }

        /// A chat or a command can be started from the page: the chats' half comes in sight for it.
        @Test(arguments: [Sight.both, .web]) func aChatStartsFromThePage(sight: Sight) async throws {
            let (rig, _, _) = try await onThePage(sight)
            defer { end(rig) }
            let starter = try #require(rig.bench.starter)
            #expect(rig.bench.sight == sight)   // asking what would start it shows nothing
            starter.run(command: "true")
            #expect(rig.bench.sight == .both && !rig.bench.placeInFront)
        }

        /// The title bar over the chats keeps its button for them, wherever the keys are.
        @Test func theAgentsGoSideBySideFromThePage() async throws {
            let (rig, _, _) = try await onThePage(.both)
            defer { end(rig) }
            #expect(!rig.bench.sideBySide)
            rig.bench.toggleSideBySide()
            #expect(rig.bench.sideBySide)
        }

        /// From a panel's list the key for the other half takes the keys there, and Esc gives them back to the page.
        @Test(arguments: [false, true]) func theKeysLeaveAPanelsList(back: Bool) async throws {
            let (rig, _, _) = try await onThePage(.both), inspector = rig.main.inspector
            defer { end(rig) }
            inspector.showSelected()
            rig.lay()
            let list = try #require(InspectorController.list(in: inspector.view))
            rig.window.makeFirstResponder(list)
            #expect(!rig.main.webHoldsKeys && rig.bench.placeInFront)
            if back {
                let escape = try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: rig.window.windowNumber, context: nil, characters: "\u{1b}",
                        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
                #expect(inspector.answer(escape))
                await turn()
                #expect(rig.main.webHoldsKeys && rig.bench.placeInFront)
            } else {
                rig.bench.switchPlace()
                #expect(try await waitFor { chatsHoldKeys(rig) && !rig.bench.placeInFront })
            }
        }

        /// The line has the keys, whatever the halves do, until ⌃` closes it on the way to the other one.
        @Test func theOtherHalfsKeyClosesTheLine() async throws {
            let (rig, place, _) = try await onThePage(.both)
            defer { end(rig) }
            place.newTab()
            let line = try #require(place.command)
            #expect(try await waitFor { line.firstResponder is NSTextView })
            rig.bench.showChats()
            #expect(try await waitFor { chatsHoldKeys(rig) })
            #expect(place.command === line && line.firstResponder is NSTextView)
            rig.bench.showWeb()
            rig.app.extensions.run("browser.switch")
            #expect(place.command == nil)
            #expect(try await waitFor { chatsHoldKeys(rig) })
        }

        /// A click on a row of the list leads to what it stands for, also when the chats' half has it in front already.
        @Test(arguments: [Sight.both, .web], ["chat", "project", "page"])
        func aRowLeadsToTheChats(sight: Sight, row: String) async throws {
            let (rig, _, area) = try await onThePage(.both), sidebar = rig.main.sidebar
            defer { end(rig) }
            area.open(TabURI.session("s2"))
            #expect(try await waitFor { rig.bench.focusedTab == TabURI.session("s2") })
            rig.see(sight)
            rig.bench.showWeb()
            #expect(rig.bench.sight == sight && rig.bench.placeInFront)
            if row == "page" {
                rig.bench.showPage(try #require(area.layout.focusedGroup?.selectedTab?.id), workspace: "a")
            } else {
                let key = row == "chat" ? "a:s2" : "p:r1"
                let node = try #require(sidebar.node(key), "\(sidebar.outline.numberOfRows) rows")
                sidebar.outline.selectRowIndexes([sidebar.outline.row(forItem: node)], byExtendingSelection: false)
                rig.bench.showWeb()
                sidebar.chose(row: sidebar.outline.row(forItem: node))
            }
            #expect(rig.bench.sight == .both && !rig.bench.placeInFront)
        }

        /// The main window's page has nothing to say about a group in a window of its own.
        @Test func aGroupInItsOwnWindowShowsItsOwnKeys() async throws {
            let (rig, _, area) = try await onThePage(.both), pane = try #require(area.layout.focused)
            defer { end(rig) }
            #expect(area.groupViews[pane]?.strip.focused == false)
            rig.bench.moveToOwnWindow("a")
            defer { rig.bench.returnToMain("a") }
            rig.bench.webHasKeys = true
            area.refreshGroup(pane)
            #expect(area.groupViews[pane]?.strip.focused == true)
        }
    }
}
