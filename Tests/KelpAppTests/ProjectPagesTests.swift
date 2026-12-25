import AppKit
import Core
import TestSupport
import Testing
import WebKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// Pages given to every agent of a project: a folder of the browser's list that belongs to it.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PagesOfProjects {
        /// Given from its menu, a tab goes in the project's folder, which says whom it is for. Given again, it is out.
        @Test func aTabIsGivenToEveryAgentOfAProject() async throws {
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            func item(_ id: String) throws -> NSMenuItem {
                let give = try #require(place.side.menu(for: id)?.items.first { $0.title == "Give to" })
                return try #require(give.submenu?.items.first { $0.title == "Every Agent in Atlas" })
            }
            func told() -> [String] { rig.app.uiState.strings(GivenPages.key("r1")) }
            let one = place.tabs.open("https://tides.example/"), two = place.tabs.open("https://maps.example/")
            #expect(try item(one).state == .off)
            try choose(item(one))
            try choose(item(two))
            let folder = try #require(place.tabs.groups.first { $0.given == "r1" })
            #expect(folder.name == "Atlas" && place.tabs.groups.count { $0.given == "r1" } == 1)
            #expect(place.folders.note(folder, count: 2)?.words == "For agents")
            #expect(try item(one).state == .on)
            #expect(try await waitFor { told() == ["https://tides.example/", "https://maps.example/"] })

            // The page given is the one its tab stands for, wherever the user goes in it.
            try place.tabs.pages[#require(place.tabs.index(one))].address = "https://mail.example/"
            await mainActorTurns()
            #expect(told() == ["https://tides.example/", "https://maps.example/"])

            try choose(item(one))
            #expect(place.tabs[one]?.group == nil)
            #expect(try await waitFor { told() == ["https://maps.example/"] })
            place.tabs.ungroup(folder.id)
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
            place.give(id, toProject: rig.app.repos[0])
            #expect(try await waitFor { FileManager.default.fileExists(atPath: file.path) })
            #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix("High tide at six"))

            try await load(base + "/letters")
            await place.given.write()
            #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix("High tide at six"))

            place.give(id, toProject: rig.app.repos[0])
            #expect(try await waitFor { !FileManager.default.fileExists(atPath: file.path) })
            await place.given.write()
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }

        private func choose(_ item: NSMenuItem) throws {
            #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
        }
    }
}
