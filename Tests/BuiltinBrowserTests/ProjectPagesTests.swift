import AppKit
import Core
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// Pages given to every agent of a project: a folder of the browser's list that belongs to it.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PagesOfProjects {
        /// The pages of a project's folder are given to its agents, until they or the folder go.
        @Test func aFoldersPagesAreGivenToAProject() async throws {
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            func told() -> [String] { rig.app.uiState.strings(GivenPages.key("r1")) }
            let one = place.tabs.open("https://tides.example/"), two = place.tabs.open("https://maps.example/")
            let id = place.tabs.makeGroup("Research", with: [one, two])
            place.tabs.change(group: id) { $0.given = "r1" }
            #expect(place.folders.note(try #require(place.tabs.group(id)), count: 2)?.words == "For agents")
            #expect(try await waitFor { told() == ["https://tides.example/", "https://maps.example/"] })

            // The page given is the one its tab stands for, wherever the user goes in it.
            try place.tabs.pages[#require(place.tabs.index(one))].address = "https://mail.example/"
            await mainActorTurns()
            #expect(told() == ["https://tides.example/", "https://maps.example/"])

            place.tabs.move(one, to: .loose(0))
            #expect(try await waitFor { told() == ["https://maps.example/"] })
            place.tabs.ungroup(id)
            #expect(try await waitFor { rig.app.uiState[GivenPages.key("r1")] == nil })
        }

        /// Any folder can be a project's, but for one that fills itself, and in a private space none.
        @Test func aFolderIsGivenFromItsMenu() throws {
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            func item(_ folder: String) -> NSMenuItem? {
                place.side.menu(of: folder)?.items.first { $0.title == "For Agents in" }?.submenu?.items.first
            }
            let folder = place.tabs.makeGroup("Research"),
                live = place.tabs.makeLive("Atlas", from: .init(project: "r1"))
            #expect(item(live) == nil && item(folder)?.title == "Atlas" && item(folder)?.state == .off)
            try choose(#require(item(folder)))
            #expect(place.tabs.group(folder)?.given == "r1" && item(folder)?.state == .on)
            try choose(#require(item(folder)))
            #expect(place.tabs.group(folder)?.given == nil)
            place.all.openPrivate()
            #expect(place.projectsToGive.isEmpty)
            place.all.remove(place.all.current)
        }

        /// A space that locks takes back what its folders gave, open or shut, and gives no more.
        @Test func aSpaceThatLocksGivesNothing() async throws {
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            place.all.add("Bank")
            let space = place.all.current, tab = place.tabs.open("https://bank.example/")
            let folder = place.tabs.makeGroup("Accounts", with: [tab])
            place.tabs.change(group: folder) { $0.given = "r1" }
            let key = GivenPages.key("r1")
            #expect(try await waitFor { rig.app.uiState.strings(key) == ["https://bank.example/"] })
            place.unlocked.insert(space)
            place.all.change(space) { $0.locks = true }
            #expect(try await waitFor { rig.app.uiState[key] == nil })
            let given = try #require(place.tabs.group(folder))
            #expect(place.projectsToGive.isEmpty && place.note(given: given) == nil)
        }

        /// The page's words are in a file while it is given, and only from the page itself.
        @Test(.timeLimit(minutes: 1)) func aGivenPagesTextIsKeptWhileItIsGiven() async throws {
            let (server, base) = try await serving { request in
                let said = request.hasPrefix("GET /tides") ? "High tide at six" : "My letters"
                let body = "<html><body><p>\(said)</p></body></html>"
                return "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            }
            defer { server.cancel() }
            let rig = try AskRig(), place = rig.place, address = base + "/tides"
            defer { rig.window.orderOut(nil) }
            let file = GivenPages.file(address, "r1", in: Paths.root), id = try #require(place.tabs.front)
            func load(_ address: String) async throws {
                rig.tab.web.load(URLRequest(url: try #require(URL(string: address))))
                #expect(try await waitFor(20) { rig.tab.web.url?.absoluteString == address && !rig.tab.web.isLoading })
                await mainActorTurns()
            }
            try await load(address)
            #expect(try await waitFor { place.tabs[id]?.address == address })
            let folder = place.tabs.makeGroup("Research", with: [id])
            place.tabs.change(group: folder) { $0.given = "r1" }
            #expect(try await waitFor { FileManager.default.fileExists(atPath: file.path) })
            #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix("High tide at six"))

            try await load(base + "/letters")
            await place.given.write()
            #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix("High tide at six"))

            place.tabs.ungroup(folder)
            #expect(try await waitFor { !FileManager.default.fileExists(atPath: file.path) })
            await place.given.write()
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }

        private func choose(_ item: NSMenuItem) throws {
            #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
        }
    }
}
