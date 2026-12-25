import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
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
        @Test(arguments: ["link", "pinned page", "other Mac", "new tab", "private tab", "history", "closed tab"])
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
            case "history": place.showCommand(history: true)
            default:
                place.tabs.open(address)
                place.tabs.front.map { place.tabs.close($0) }
                place.reopen()
            }
            #expect(rig.bench.sight == .both && rig.bench.placeInFront)
            switch what {
            case "new tab", "history": #expect(place.command?.window != nil)
            case "private tab": #expect(place.all.isPrivate && place.frontPage != nil)
            default: #expect(place.frontPage?.address.stringValue == address)
            }
        }

        /// With only the page in sight, nothing gives the keys to the chats behind it: what is typed would go to an
        /// agent nobody sees.
        @Test(arguments: ["shown", "closed", "restarted"]) func nothingUnseenGetsTheKeys(what: String) async throws {
            let (rig, _, area) = try await onThePage(.web), tab = try #require(area.layout.focusedGroup?.selectedTab)
            defer { end(rig) }
            #expect(rig.bench.sight == .web)
            switch what {
            case "shown": area.focusSelected()
            case "closed": area.drop(tab.id)
            default: area.replace(tab.uri, with: TabURI.session("s3"))
            }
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
            let (rig, _, area) = try await onThePage(.both), was = area.layout.root?.sessions.count
            defer { end(rig) }
            rig.bench.toggleSideBySide()
            #expect(area.layout.root?.sessions.count != was)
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

        /// The command bar left open over the page has the keys again on the way back, not the page under it.
        @Test func theCommandBarHasTheKeysAgain() async throws {
            let (rig, place, _) = try await onThePage(.both)
            defer { end(rig) }
            func types() -> Bool {
                guard let editor = rig.window.firstResponder as? NSText, let bar = place.command else { return false }
                return (editor.delegate as? NSView)?.isDescendant(of: bar) == true
            }
            place.newTab()
            #expect(try await waitFor { types() })
            rig.bench.switchPlace()
            #expect(try await waitFor { chatsHoldKeys(rig) })
            rig.bench.switchPlace()
            #expect(try await waitFor { types() })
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
