import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

/// A package can't name a file outside itself, by a link or by a path: nothing there is read or written.
@MainActor @Test(arguments: ["link", "linked folder", "path"]) func aPackageStaysInItsFolder(way: String) async throws {
    let files = FileManager.default,
        outside = files.temporaryDirectory.appendingPathComponent("own-\(UUID().uuidString)")
    try files.createDirectory(at: outside, withIntermediateDirectories: true)
    let secret = outside.appendingPathComponent("secret.html")
    try Data("mine".utf8).write(to: secret)
    var from = try extensionFolder()
    defer { for made in [from, outside] { try? files.removeItem(at: made) } }
    switch way {
    case "link": try files.createSymbolicLink(at: from.appendingPathComponent("x.html"), withDestinationURL: secret)
    case "linked folder":
        let link = files.temporaryDirectory.appendingPathComponent("link-\(UUID().uuidString)")
        try files.createSymbolicLink(at: link, withDestinationURL: from)
        from = link
    default:
        let up = "../" + "../" + outside.lastPathComponent + "/secret.html"
        let manifest =
            #"{"manifest_version": 3, "name": "M", "version": "1", "background": {"service_worker": "\#(up)"}}"#
        try Data(manifest.utf8).write(to: from.appendingPathComponent("manifest.json"))
        try files.createDirectory(at: WebExtensionFiles.folder, withIntermediateDirectories: true)
        try files.copyItem(at: outside, to: Paths.root.appendingPathComponent(outside.lastPathComponent))
    }
    let copy = Paths.root.appendingPathComponent(outside.lastPathComponent)
    defer { if way == "path" { try? files.removeItem(at: copy) } }
    let id = "7E57-\(way.uppercased())"
    await #expect(throws: (any Error).self) {
        try await WebExtensionFiles.keep(from, as: id, AppModel(builtins: []))
    }
    #expect(!files.fileExists(atPath: WebExtensionFiles.folder.appendingPathComponent(id).path))
    #expect(try String(contentsOf: secret, encoding: .utf8) == "mine")
    if way == "path" {
        #expect(try String(contentsOf: copy.appendingPathComponent("secret.html"), encoding: .utf8) == "mine")
    }
}

extension OneAtATime {
    /// An extension's own pages load in the browser's tabs, and other pages in the same tab after them.
    @MainActor @Test(.timeLimit(minutes: 1)) func anExtensionsPageSharesATabWithOthers() async throws {
        guard #available(macOS 15.4, *) else { return }
        let (server, address) = try await serving { _ in http("<title>Site</title>") }
        let rig = try AskRig(), place = rig.place, all = WebExtensions.of(rig.app), folder = try extensionFolder()
        defer {
            server.cancel()
            rig.window.orderOut(nil)
            try? FileManager.default.removeItem(at: folder)
        }
        let one = AddedExtension(id: "7E57-PAGES", name: "Marker", path: folder.path)
        let options = "webkit-extension://7e57-pages/options.html"
        func shows(_ title: String) async throws -> Bool {
            try await waitFor { place.frontPage?.page.title == title && place.live.count == 1 }
        }
        rig.tab.load(options)   // as after a start of Kelp, before the extension runs
        all.added = [one]
        #expect(try await waitFor { all.running[one.id] != nil })
        place.frontPage?.load(options)
        #expect(try await shows("Its options"))
        place.frontPage?.load(address)
        #expect(try await shows("Site"))
        _ = try await place.frontPage?.web.evaluateJavaScript("location = '\(options)'; 0")
        // A site can't go there: WebKit refuses it.
        #expect(try await waitFor { place.frontPage?.loadError != nil })
        #expect(place.frontPage?.asked.extensionPage == nil)
        place.frontPage?.load(options)
        #expect(try await shows("Its options"))
        all.turn(one.id, on: false)
        #expect(try await waitFor { all.running.isEmpty })

        // From the private pages it opens among the usual ones, and hears nothing of the private.
        all.turn(one.id, on: true)
        #expect(try await waitFor { all.running[one.id] != nil })
        let usual = place.all.current
        place.newPrivateTab()
        #expect(place.all.isPrivate)
        place.open(options, inFront: false, inPrivate: false)
        #expect(place.all.isPrivate && place.all.tabs.pages.count == 1)
        place.open(options, inPrivate: false)
        #expect(place.all.current == usual && place.frontPage?.isPrivate == false)
    }

    /// One from Chrome's store has the name and the address it has there: a server that answers only those (Raindrop's)
    /// answers it, also when other pages were open before it came. Adding it once more leaves it as it is.
    @MainActor @Test(.timeLimit(minutes: 2)) func aStoresExtensionIsKnownByItsServer() async throws {
        guard #available(macOS 15.4, *) else { return }
        let id = "ponmlkjihgfedcbaponmlkjihgfedcba", home = "chrome-extension://\(id)"
        let (server, address) = try await serving { request in
            let known = request.lowercased().contains("origin: \(home)\r\n")
            return http("welcome", more: known ? "Access-Control-Allow-Origin: \(home)\r\n" : "")
        }
        let rig = try AskRig(), all = WebExtensions.of(rig.app)
        defer {
            server.cancel()
            all.turn(id, on: false)
            WebExtensionFiles.remove(id)
            rig.window.orderOut(nil)
        }
        rig.tab.web.loadHTMLString("<title>Before</title>", baseURL: URL(string: "https://a.example"))
        #expect(try await waitFor(40) { rig.tab.page.title == "Before" })
        all.fetch = { _ in try extensionFolder() }   // a folder: a package is unpacked by the daemon
        let package = ExtensionStores.Package(id: id, url: try #require(URL(string: "https://store.example/x.crx")))
        async let adding: Void = all.add(package)
        _ = try await rig.answer(true)
        await adding
        #expect(all.added.map(\.id) == [id])
        #expect(try await waitFor(40) { all.running[id] != nil })
        await all.add(package)
        #expect(all.added.count == 1 && rig.window.attachedSheet == nil)
        #expect(FileManager.default.fileExists(atPath: all.added[0].path))
        let page = try #require(rig.place.open(home + "/options.html"))
        #expect(try await waitFor(40) { page.page.title == "Its options" })
        let said = try await page.web.callAsyncJavaScript(
            "return chrome.runtime.id + ' ' + await (await fetch(address)).text()",
            arguments: ["address": address], contentWorld: .page)
        #expect(said as? String == id + " welcome")
    }

    /// What the user allowed an extension later holds when it starts again; what it kept goes with it, running or not.
    @MainActor @Test(.timeLimit(minutes: 1), arguments: [false, true])
    func whatAnExtensionWasAllowedIsKept(runs: Bool) async throws {
        guard #available(macOS 15.4, *) else { return }
        let rig = try AskRig(), all = WebExtensions.of(rig.app)
        let folder = try extensionFolder()
        defer {
            rig.window.orderOut(nil)
            try? FileManager.default.removeItem(at: folder)
        }
        let id = runs ? "abcdefghabcdefghabcdefghabcdefgh" : "7E57-ALLOWED"   // at Chrome's address, and at WebKit's
        all.added = [AddedExtension(id: id, name: "Marker", path: folder.path)]
        #expect(try await waitFor { all.running[id] != nil })
        let context = try #require(all.running[id])
        #expect(!context.hasPermission(.cookies))
        for yes in [false, true] {
            let asked = Task {
                await all.webExtensionController(
                    all.controller, promptForPermissions: [.cookies], in: nil, for: context)
            }
            _ = try await rig.answer(yes)
            #expect(await asked.value.0 == (yes ? [.cookies] : []))
            #expect(all.added.first?.allowed == (yes ? ["cookies"] : nil))
        }
        all.added[0].allowed?.append("https://more.example/*")
        all.turn(id, on: false)
        #expect(try await waitFor { all.running.isEmpty })
        all.turn(id, on: true)
        #expect(try await waitFor { all.running[id]?.hasPermission(.cookies) == true })
        #expect(all.running[id]?.hasAccess(to: try #require(URL(string: "https://more.example/a"))) == true)

        let types = WKWebExtensionController.allExtensionDataTypes
        var record: WKWebExtension.DataRecord?
        func kept() async throws -> Int {
            record = await all.controller.dataRecord(ofTypes: types, for: try #require(all.running[id]))
            return record?.totalSizeInBytes ?? 0
        }
        let options = try #require(all.running[id]?.optionsPageURL).absoluteString
        let page = try #require(rig.place.open(options))
        #expect(try await waitFor { page.page.title == "Its options" })
        let own = """
            await new Promise((done, not) => {
                const open = indexedDB.open('vault');
                open.onsuccess = done; open.onerror = not;
            });
            await chrome.storage.local.set({ kept: 'words' });
            localStorage.kept = 'words';
            """
        let isKept = try await waitFor {
            _ = try await page.web.callAsyncJavaScript(own, contentWorld: .page)
            if try await kept() > 0 { return true }
            print("kept \(record.map { "\($0.containedDataTypes) \($0.errors)" } ?? "no record")")
            return false
        }
        #expect(isKept, "\(record.map { "\($0.containedDataTypes) \($0.errors)" } ?? "no record")")
        if !runs {
            all.turn(id, on: false)
            #expect(try await waitFor { all.running.isEmpty })
        }
        // One of its pages sleeps, in a space that isn't shown.
        let asleep = PlaceTabs.Page(id: "asleep", address: options)
        rig.place.all.spaces.append(
            PlaceSpaces.Space(id: "other", name: "Other", icon: "star", tabs: PlaceTabs(pages: [asleep])))
        let one = try #require(all.added.first)
        await all.forget(one)
        #expect(all.running.isEmpty)
        #expect(rig.place.live.values.allSatisfy { !BrowserTab.isExtensions($0.web.url) })
        let left = rig.place.all.spaces.flatMap(\.tabs.pages).map(\.address)
        #expect(left.allSatisfy { !BrowserTab.isExtensions(URL(string: $0)) }, "\(left)")
        all.turn(id, on: true)
        #expect(try await waitFor { all.running[id] != nil })
        #expect(try await kept() == 0)
        let again = try #require(rig.place.open(options))
        #expect(try await waitFor { again.page.title == "Its options" })
        let still = try await again.web.callAsyncJavaScript(
            "return (await indexedDB.databases()).length + ' ' + localStorage.length", contentWorld: .page)
        #expect(still as? String == "0 0", "\(still ?? "nothing")")
    }
}
