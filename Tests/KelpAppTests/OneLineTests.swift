import Agents
import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// The one line over the window (⌘T, ⌘N): it finds pages and chats, and gives an agent what is typed as its task.

/// Agents that are installed as far as the app knows, and no pages visited, until it's gone.
@MainActor final class KnownPages {
    private let kept = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    init(_ agents: [String]) {
        UserDefaults.standard.setVolatileDomain(
            kept.merging(["agents.available": agents, BrowserHistory.key: [String]()]) { $1 },
            forName: UserDefaults.argumentDomain)
    }
    /// The pages visited, newest first.
    func visited(_ pages: [String]) {
        let now = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(
            now.merging([BrowserHistory.key: pages]) { $1 }, forName: UserDefaults.argumentDomain)
    }
    func end() { UserDefaults.standard.setVolatileDomain(kept, forName: UserDefaults.argumentDomain) }
}

/// The window with two chats, and a page beside them.
@MainActor final class LineRig {
    let known = KnownPages(["claude"]), halves: HalvesRig, place: BrowserPlace
    var app: AppModel { halves.app }
    init(sight: Sight = .both) throws {
        halves = try HalvesRig()
        for (index, title) in ["Dark mode", "Share a tide"].enumerated() { halves.app.sessions[index].title = title }
        place = BrowserPlace.made(halves.app)
        place.restore()
        halves.see(sight)
    }
    func end() {
        place.closeCommand()
        halves.see(.chats)
        halves.end()
        known.end()
    }
    func press(_ command: String) throws {
        halves.delegate.runCommand(halves.delegate.item(try #require(app.extensions.command(command))))
    }
    func chat(_ index: Int) -> ListedChat { place.openChats.first { $0.id == app.sessions[index].id }! }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct OneLine {
        /// The words typed can be a search, or a task for the chat in use or a new one. The key says which is first.
        @Test func itsKeySaysWhatComesFirst() async throws {
            let rig = try LineRig(), place = rig.place
            defer { rig.end() }
            rig.halves.bench.focus(session: "s1")
            #expect(try await waitFor { rig.halves.bench.agentInFront?.id == "s1" })
            let ask = AddressSuggestions.Row.tell(rig.chat(0), "low water"),
                search = AddressSuggestions.Row.search("low water")
            let new = AddressSuggestions.Row.start(repo: "r1", name: "Atlas", "low water")
            #expect(place.commandRows("low water") == [search, ask, new])
            #expect(place.commandRows("low water", chats: true) == [new, ask, search])

            rig.app.sessions[0].status = .waiting   // the words would be typed into its question
            #expect(place.commandRows("low water") == [search, new])
        }

        /// Open chats are found by any longer word of theirs that is typed, beside the open tabs.
        @Test func itFindsChatsByTheirNames() throws {
            let rig = try LineRig(), place = rig.place
            defer { rig.end() }
            let id = place.tabs.open("https://guide.example/dark", inFront: false), tab = try #require(place.tabs[id])
            func found(_ typed: String, chats: Bool = false) -> [AddressSuggestions.Row] {
                place.commandRows(typed, chats: chats).filter {
                    switch $0 {
                    case .chat, .tab: true
                    default: false
                    }
                }
            }
            #expect(found("dark") == [.tab(tab), .chat(rig.chat(0))])
            #expect(found("dark", chats: true) == [.chat(rig.chat(0)), .tab(tab)])
            #expect(found("make the tide dark").count == 2)   // a task names the chats it may be for
            #expect(found("a").isEmpty == false && found("make a list").isEmpty)
        }

        /// Without words ⌘T lists the pages seen last, and ⌘N a new chat, then the chats. The one in sight isn't there.
        @Test func withoutWordsItListsWhatWasUsedLast() async throws {
            let rig = try LineRig(), place = rig.place
            defer { rig.end() }
            rig.halves.bench.focus(session: "s1")
            #expect(try await waitFor { place.chat == "s1" })
            #expect(place.commandRows("") == [.chat(rig.chat(1))])
            #expect(
                place.commandRows("", chats: true) == [.start(repo: "r1", name: "Atlas", ""), .chat(rig.chat(1))])
        }

        /// Those of a kind stand together, under one heading.
        @Test func whatIsOfAKindStandsTogether() throws {
            let rig = try LineRig(sight: .web), place = rig.place
            defer { rig.end() }
            let pages = (0..<12).map { "https://tides.example/kinds/\($0)" }
            for page in pages where page.hasSuffix("1") || page < pages[6] { place.tabs.open(page, inFront: false) }
            rig.known.visited(pages)
            func kinds(chats: Bool) -> String {
                place.commandRows("", chats: chats).map {
                    switch $0 {
                    case .start: "+"
                    case .chat: "c"
                    case .tab: "t"
                    case .visited: "v"
                    default: "?"
                    }
                }.joined()
            }
            #expect(kinds(chats: false) == "ttttccvv")   // more tabs are open, and leave room for what isn't
            #expect(kinds(chats: true) == "+ccttv")
        }

        /// It stands over the middle of its page, or of the window while there is none in sight.
        @Test(arguments: [Sight.web, .both, .chats]) func itStandsOverItsPage(sight: Sight) throws {
            let rig = try LineRig(sight: sight), place = rig.place, window = rig.halves.window
            defer { rig.end() }
            window.layoutIfNeeded()
            place.showCommand()
            let line = try #require(place.command)
            var middle = window.frame.midX
            if sight != .chats {
                let card = try #require(place.frontPage?.placeBar.card)
                middle = window.convertToScreen(card.convert(card.bounds, to: nil)).midX
            }
            #expect(line.frame == PlaceCommand.frame(in: window.frame, middle: middle))
        }

        /// As near to that middle as the window has room for it.
        @Test(arguments: [(800.0, 460.0), (700, 360), (1500, 920), (100, 0)])
        func itStaysInTheWindow(middle: CGFloat, start: CGFloat) {
            let frame = PlaceCommand.frame(in: NSRect(x: 0, y: 0, width: 1600, height: 900), middle: middle)
            #expect(frame.minX == start && frame.width == 680 && frame.maxY == 740)
        }

        /// Its card ends at the last row. More rows than there is room for scroll in it.
        @Test(arguments: [(2, false), (120, true)]) func itsCardIsAsHighAsItsRows(pages: Int, fills: Bool) async throws
        {
            let rig = try LineRig(sight: .web), place = rig.place
            defer { rig.end() }
            rig.known.visited((0..<pages).map { "https://tides.example/\($0)" })
            place.showCommand(.history)
            let view = try #require(place.command?.contentView)
            func isDrawn(_ up: CGFloat) -> Bool {
                view.layoutSubtreeIfNeeded()
                guard let shot = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
                view.cacheDisplay(in: view.bounds, to: shot)
                let scale = CGFloat(shot.pixelsHigh) / view.bounds.height
                let y = shot.pixelsHigh - Int(up * scale)
                return shot.colorAt(x: shot.pixelsWide / 2, y: y).map { $0.alphaComponent > 0.9 } ?? false
            }
            #expect(try await waitFor { isDrawn(view.bounds.height - Metrics.blockGap - Metrics.pageTop) })
            #expect(isDrawn(Metrics.blockGap + Metrics.gapWide) == fills)
        }

        /// At a page ⌘N asks for the task. With only the chats there it doesn't (`theWordsReachTheAgent`).
        @Test(arguments: [(Sight.both, true), (.web, true), (.chats, false)])
        func aNewChatIsAskedForBesideAPage(sight: Sight, asks: Bool) throws {
            let rig = try LineRig(sight: sight)
            defer { rig.end() }
            if asks { rig.halves.bench.showWeb() }
            try rig.press("workspace.new")
            #expect(rig.place.command.map { $0.list.first } == (asks ? .chats : nil))
            #expect(rig.halves.bench.sight == sight)
        }

        /// The key that opened the line closes it, the other one only changes what comes first, and ⌘W closes no tab.
        @Test func theKeysWhileItIsOpen() async throws {
            let rig = try LineRig(), place = rig.place, front = try #require(place.tabs.front)
            defer { rig.end() }
            rig.halves.bench.showWeb()
            try rig.press("workspace.new")
            let line = try #require(place.command)
            #expect(line.isVisible && line.parent === rig.halves.window)
            try rig.press("terminal.new")
            #expect(place.command === line && line.list.first == .pages)
            try rig.press("editor.closeTab")
            await Task {}.value   // a tab closes a turn later
            #expect(place.command == nil && place.tabs[front] != nil)
            try rig.press("workspace.new")
            try rig.press("workspace.new")
            #expect(place.command == nil)
        }

        /// The line comes over whatever is in sight. With nothing chosen, it leaves everything as it was.
        @Test(arguments: [Sight.chats, .both, .web]) func itComesOverWhatIsInSight(sight: Sight) throws {
            let rig = try LineRig(sight: sight), place = rig.place
            defer { rig.end() }
            place.tabs.open("https://tides.example/")
            try rig.press("browser.new")
            #expect(place.command?.parent === rig.halves.window && rig.halves.bench.sight == sight)
            place.command?.cancelOperation(nil)
            #expect(place.command == nil && rig.halves.bench.sight == sight)
        }

        /// ⇧⌘B, and Browser under a pane's "+", open the line from the agents too. What is chosen on it is a tab of the
        /// user's: in the whole window, or in the page's half. The chats get no tab.
        @Test(arguments: [Sight.chats, .both], ["key", "plus"])
        func aTabOpensFromTheAgents(sight: Sight, by way: String) throws {
            let rig = try LineRig(sight: sight), place = rig.place, bench = rig.halves.bench, app = rig.app
            defer { rig.end() }
            bench.showChats()
            let seen = place.tabs.open("https://tides.example/"), before = bench.layouts["a"].allTabs.map(\.uri)
            if way == "key" {
                try rig.press("browser.new")
            } else {
                try #require(app.extensions.all.editors.first { $0.id == "browser.new" }).open(.of(app), in: app)
            }
            #expect(place.command?.list.first == .pages && bench.layouts["a"].allTabs.map(\.uri) == before)
            // Out of sight among the agents, the tab in front is one to go to.
            #expect(place.commandRows("tides").contains(.tab(try #require(place.tabs[seen]))) == (sight == .chats))
            place.closeCommand()
            place.openNew(.search("https://guide.example/"))
            #expect(place.tabs[place.tabs.front]?.address == "https://guide.example/")
            #expect(bench.sight == (sight == .chats ? .web : .both) && bench.placeInFront)
        }

        /// ⌘N asks for the task only where the keys are at a page. ⌘W on the last tab, a blank one, ends at the chats.
        @Test func theKeysSayWhatACommandIsFor() throws {
            let rig = try LineRig(), place = rig.place, bench = rig.halves.bench
            defer { rig.end() }
            bench.focusChats()
            #expect(bench.sight == .both && !bench.placeInFront)
            bench.askNewChat()
            #expect(place.command == nil)
            bench.showWeb()
            bench.askNewChat()
            #expect(place.command != nil)
            place.closeCommand()
            place.tabs = PlaceTabs(pages: [.init(id: "blank", address: PlaceTabs.blank)])
            place.run("editor.closeTab")
            #expect(place.tabs.pages.map(\.id) == ["blank"] && bench.sight == .chats)
        }

        /// Another window of Kelp's that takes the keys closes the line, and so does its half going away.
        @Test func itGoesWhenTheUserGoesOn() throws {
            let rig = try LineRig(), place = rig.place, other = NSWindow()
            defer { rig.end() }
            place.showCommand()
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: place.command)
            #expect(place.command != nil)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: other)
            #expect(place.command == nil)
            place.showCommand()
            #expect(place.command?.hidesOnDeactivate == false)   // while another app is in front it's there
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: place.command)
            #expect(place.command != nil)   // the first one, on its way out, says nothing any more
            rig.halves.see(.chats)
            #expect(place.command == nil)
        }

        /// A new chat starts with the words, and the chat in use gets them as a message. With only the chats there ⌘N
        /// starts one at once.
        @Test(.timeLimit(minutes: 1)) func theWordsReachTheAgent() async throws {
            let known = KnownPages(["standin"])
            defer { known.end() }
            let rig = try await AppRig(), app = rig.app, heard = rig.root.appendingPathComponent("heard.txt").path
            defer { rig.done() }
            let agents = rig.root.appendingPathComponent("agents")
            try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
            let standIn = AgentManifest(
                id: "standin", name: "Stand-in", command: "/bin/sh",
                args: ["-c", "stty -echo; echo \"$1\" > '\(heard)'; exec cat >> '\(heard)'", "sh"])
            try JSONEncoder().encode(standIn).write(to: agents.appendingPathComponent("standin.json"))
            app.agents = [standIn]
            app.settings.apply([SettingKeys.defaultAgent.key: .string("standin")])
            app.extensions.reload()
            let main = MainWindowController(app: app)
            defer { main.window?.orderOut(nil) }
            app.workbench.show(workspace: rig.workspace.id)
            let place = try app.workbench.openBrowser()
            place.restore()
            func text() -> String { (try? String(contentsOfFile: heard, encoding: .utf8)) ?? "" }

            let new = place.commandRows("Count the tides", chats: true).first
            #expect(new == .start(repo: rig.project.id, name: rig.project.name, "Count the tides"))
            place.openNew(try #require(new))
            #expect(try await waitFor(20) { text().contains("Count the tides") })
            #expect(try await waitFor { place.chat != nil && app.workbench.sight == .chats })

            let ask = try #require(
                place.commandRows("And the boats").first { if case .tell = $0 { true } else { false } })
            place.openNew(ask)
            #expect(try await waitFor(20) { text().contains("And the boats") })
            #expect(app.sessions.count == 1)

            app.workbench.see(.chats)
            app.workbench.askNewChat()
            #expect(try await waitFor(20) { app.sessions.count == 2 })
            #expect(place.command == nil)
        }
    }
}
