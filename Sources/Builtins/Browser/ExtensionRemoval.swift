// What an extension kept goes with it. WebKit removes that only for one that runs, and only what it kept through its
// own API, not what its pages did as pages do. So one with nothing in it runs in its place, at the same address.
import Combine
import Core
import Foundation
import KelpKit
import WebKit
import os

@available(macOS 15.4, *)
extension WebExtensions {
    private static let emptyFiles = [
        "manifest.json": #"{"manifest_version": 3, "name": "Kelp", "version": "1", "description": "Empty"}"#,
        "empty.html": #"<script src="empty.js"></script>"#,
        "empty.js": """
        (async () => {
            localStorage.clear();
            for (const { name } of await indexedDB.databases()) await new Promise(done => {
                const going = indexedDB.deleteDatabase(name);
                going.onsuccess = going.onerror = done;   // once a page that closes now lets go
            });
            for (const name of await caches.keys()) await caches.delete(name);
        })().finally(() => { document.title = 'done'; });
        """
    ]

    func forget(_ one: AddedExtension) async {
        turn(one.id, on: false)
        // Its own pages go with it, as in Chrome: open, they would hold what they keep, and asleep, wake to nothing.
        let host = one.id.lowercased()
        for page in place?.all.spaces.flatMap(\.tabs.pages) ?? [] {
            let url = place?.live[page.id]?.web.url ?? URL(string: page.address)
            if BrowserTab.isExtensions(url), url?.host?.lowercased() == host { place?.close(page.id) }
        }
        stop(one.id)
        let files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { ExtensionStores.drop(folder) }
            for (name, text) in Self.emptyFiles { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
            let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
            Self.name(context, one.id)
            try controller.load(context)
            defer { Logger.kelp("browser").attempt("ending an empty extension") { try controller.unload(context) } }
            let types = WKWebExtensionController.allExtensionDataTypes
            if let kept = await controller.dataRecord(ofTypes: types, for: context) {
                await withCheckedContinuation { done in
                    controller.removeData(ofTypes: types, from: [kept]) { done.resume() }
                }
            }
            guard let setup = context.webViewConfiguration else { return }
            let page = WKWebView(frame: .zero, configuration: setup)
            page.load(URLRequest(url: context.baseURL.appendingPathComponent("empty.html")))
            let titles = page.publisher(for: \.title).timeout(.seconds(10), scheduler: DispatchQueue.main)
            for await title in titles.values where title == "done" { break }
        } catch { Logger.kelp("browser").error("removing what an extension kept: \(error)") }
    }
}
