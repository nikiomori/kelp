import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A click on the small picture of an agent's page shows the page on a card over the chats, under which nothing moves.

private let first = TabURI.session("s1"), second = TabURI.session("s2")
private let ones = TabURI.agentPage("about:blank#one", session: "s1")

extension OneAtATime {
    @MainActor @Suite(.serialized) struct SmallPageOnItsCard {
        /// A small page of the first chat's, with the chats alone in the window, opened as a click on its picture does.
        @MainActor private struct Rig {
            let chats: ChatPagesRig, tab: TabRef, page: BrowserTab, small: SmallPages
            var bench: Workbench { chats.bench }
            var area: EditorArea { chats.area }
            var card: PlaceGlance? { area.look?.card as? PlaceGlance }

            init(_ sight: Sight = .chats) throws {
                chats = try ChatPagesRig()
                chats.halves.see(sight)
                chats.area.select(try chats.tab(first).id)
                tab = try chats.opens(ones)
                page = try #require(chats.bench.content(tab, in: "a") as? BrowserTab)
                small = SmallPages(app: chats.halves.app, session: "s1")
            }
            func open() throws {
                small.open(try #require(small.entries.first))
                chats.halves.lay()
            }
            func press(_ tip: String) throws {
                let buttons = card?.allSubviews(of: IconButton.self) ?? []
                let button = try #require(buttons.first { $0.toolTip?.hasPrefix(tip) == true })
                button.onClick?()
            }
            var keysAreOnTheCard: Bool { chats.halves.window.firstResponder === card && card != nil }
        }
        private func esc(_ rig: Rig) throws -> NSEvent {
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: rig.chats.halves.window.windowNumber, context: nil, characters: "\u{1B}",
                    charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        }

        /// The card covers the chats, whose panes and places stay as they were. It has the keys and the page's
        /// commands.
        @Test func nothingMovesUnderIt() throws {
            let rig = try Rig()
            defer { rig.chats.end() }
            rig.chats.halves.lay()
            let layout = rig.area.layout, place = rig.area.view.placeInWindow, size = rig.area.view.frame.size
            try rig.open()
            let card = try #require(rig.card)
            #expect(rig.bench.sight == .chats && rig.area.layout == layout)
            #expect(rig.area.view.placeInWindow == place && rig.area.view.frame.size == size)
            #expect(card.frame.size == size && rig.page.view.isDescendant(of: card))
            #expect(rig.keysAreOnTheCard && rig.bench.focusedContent === rig.page)
            #expect(rig.bench.smallPages(of: "s1") == [rig.tab])   // its picture is still there, under the card
            #expect(rig.area.attendedSessions == ["s1"] && rig.area.sessionsInSight == nil)   // what it says isn't read
            try rig.press("Close")
            #expect(rig.area.sessionsInSight == ["s1"])
        }

        /// It fades in from nothing; under Reduce Motion it is there at once.
        @Test(arguments: [false, true]) func itFadesIn(reduced: Bool) throws {
            Motion.pinned = reduced
            defer { Motion.pinned = nil }
            let rig = try Rig()
            defer { rig.chats.end() }
            try rig.open()
            let fade = try #require(rig.card).layer?.animation(forKey: "opacity") as? CABasicAnimation
            #expect(fade?.fromValue as? Float == (reduced ? nil : 0))
        }

        /// Each way back leaves the chat and its page as they were, the keys in the chat, and the page its agent's.
        @Test(arguments: ["esc", "cross", "beside it", "close tab"]) func itGoesBack(way: String) async throws {
            let rig = try Rig(), layout = rig.area.layout
            defer { rig.chats.end() }
            rig.page.watch()
            try rig.open()
            let card = try #require(rig.card)
            switch way {
            case "esc":
                let key = try esc(rig)
                rig.page.userActed(key)   // what watches the user's keys hears it first
                card.keyDown(with: key)
            case "cross": try rig.press("Close")
            case "beside it":
                let edge = card.convert(NSPoint(x: 4, y: card.bounds.midY), to: nil)
                card.mouseDown(with: rig.chats.halves.hand.event(.leftMouseDown, edge))
            default: rig.chats.halves.app.extensions.run("editor.closeTab")
            }
            #expect(rig.card == nil && card.superview == nil && rig.page.drive?.takenOver == false)
            #expect(rig.area.layout == layout && rig.bench.smallPages(of: "s1") == [rig.tab])
            #expect(try await waitFor { rig.bench.focusedContent?.uri == first && !rig.keysAreOnTheCard })
        }

        /// Its other button puts the page beside the chat, as the row under the chat's tab does.
        @Test func itGoesBesideTheChat() throws {
            let rig = try Rig()
            defer { rig.chats.end() }
            try rig.open()
            try rig.press("With the Chat")
            rig.chats.halves.lay()
            #expect(rig.card == nil && rig.bench.sight == .both && rig.chats.beside == ones && rig.bench.webHasKeys)
            #expect(rig.page.view.isDescendant(of: rig.chats.place.half))
        }

        /// Where a page stands beside the chat already, the click shows this one there.
        @Test func aPageBesideTheChatGivesWayToIt() throws {
            let rig = try Rig(.both)
            defer { rig.chats.end() }
            #expect(rig.chats.beside == rig.chats.own)
            try rig.open()
            #expect(rig.card == nil && rig.chats.beside == ones && rig.bench.webHasKeys)
        }

        /// It goes with its chat, and with the page: what the user goes to isn't covered.
        @Test(arguments: ["another chat", "another group", "the page beside", "the page closed"])
        func itGoesOnceSomethingElseIsChosen(what: String) async throws {
            let rig = try Rig(), app = rig.chats.halves.app
            defer { rig.chats.end() }
            app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "more", path: "/tmp/atlas"))
            try rig.open()
            #expect(rig.card != nil)
            switch what {
            case "another chat": rig.area.select(try rig.chats.tab(second).id)
            case "another group": rig.bench.show(workspace: "b")
            case "the page beside": rig.bench.showSmallPage(rig.tab.id, workspace: "a")
            default: rig.area.closeTab(rig.tab.id)
            }
            #expect(try await waitFor { rig.card == nil })
            #expect(!rig.keysAreOnTheCard)
            if what == "the page beside" { #expect(rig.chats.beside == ones) }
        }

        /// What an agent opens meanwhile builds the panes under it anew, and it stays.
        @Test func itStaysWhileThePanesChange() async throws {
            let rig = try Rig()
            defer { rig.chats.end() }
            try rig.open()
            let card = rig.card, panes = rig.area.layout.root
            #expect(card != nil)
            rig.area.showAside("file:/tmp/atlas/a.txt", split: .right)
            await mainActorTurns()
            #expect(rig.area.layout.root != panes && rig.card === card && card?.window != nil)
            #expect(try await waitFor { rig.keysAreOnTheCard })
        }

        /// A group in a window of its own has the card there.
        @Test func aGroupsOwnWindowHasItToo() throws {
            let rig = try Rig()
            defer { rig.chats.end() }
            rig.bench.moveToOwnWindow("a")
            defer { rig.bench.returnToMain("a") }
            try rig.open()
            #expect(rig.card != nil && rig.card?.window === rig.chats.halves.main.editors.ownWindow("a"))
            #expect(rig.area.layout.isSmall(rig.tab.id))
        }

        /// ⌘R on the card loads the page again, not Run.
        @Test func itsKeysAreThePages() throws {
            let rig = try Rig()
            defer { rig.chats.end() }
            try rig.open()
            let box = try #require(rig.page.view as? BrowserBox)
            var loads = 0
            box.reload = { loads += 1 }
            let key = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: rig.chats.halves.window.windowNumber, context: nil, characters: "r",
                    charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15))
            #expect(box.performKeyEquivalent(with: key) && loads == 1)
            rig.chats.halves.window.makeFirstResponder(nil)
            #expect(!box.performKeyEquivalent(with: key) && loads == 1)
        }

        /// However narrow the page stood, its picture is of a laptop's whole first screen, or of the size its
        /// agent gave.
        @Test(arguments: [nil, CGSize(width: 390, height: 844)]) func itsPictureIsTheWholeScreen(size: CGSize?)
            async throws
        {
            let rig = try Rig()
            defer { rig.chats.end() }
            rig.page.watch()
            rig.page.web.loadHTMLString("<title>Tide</title><h1>Tide</h1>", baseURL: URL(string: "https://tide.test/"))
            #expect(try await waitFor { rig.page.hasDrawn })
            if let size { rig.page.conditions.size = .init(Int(size.width), Int(size.height)) }
            let whole = size ?? BrowserTab.laptop
            for beside in [false, true] {
                if beside { rig.bench.showSmallPage(rig.tab.id, workspace: "a") } else { try rig.open() }
                rig.chats.halves.lay()
                #expect(rig.page.view.window != nil && (size != nil || rig.page.web.frame.width < whole.width))
                if beside { rig.chats.halves.see(.chats) } else { try rig.press("Close") }
                #expect(rig.page.web.frame.size == whole)   // at once: its agent may go on right away
                #expect(try await waitFor { rig.page.web.window == nil && rig.page.web.frame.size == whole })
                let picture = try #require(await rig.page.picture()).image.size
                #expect(abs(picture.width / picture.height - whole.width / whole.height) < 0.02)
            }
        }
    }
}
