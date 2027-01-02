// An extension and its app on this Mac.
import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import Daemon
@_spi(Window) @testable import KelpKit

private let store = "ponmlkjihgfedcbaponmlkjihgfedcbb"

extension OneAtATime {
    /// Messages go both ways while a port is open, and one alone gets one answer; an extension that didn't come from
    /// the store hears that there is no such app, whatever it calls itself.
    @Test(.timeLimit(minutes: 2), arguments: [true, false])
    func anExtensionTalksToItsApp(fromStore: Bool) async throws {
        guard #available(macOS 15.4, *) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vault-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest = """
            {"manifest_version": 3, "name": "Vault", "version": "1", "description": "x",
             "permissions": ["nativeMessaging"], "options_ui": {"page": "o.html"},
             "browser_specific_settings": {"gecko": {"id": "fox@vault.example"}}}
            """
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("manifest.json"))
        try Data("<title>o</title>".utf8).write(to: folder.appendingPathComponent("o.html"))
        let rig = try AskRig(), all = WebExtensions.of(rig.app), apps = try nativeHosts()
        let home = URL(fileURLWithPath: "/tmp/nh-\(UUID().uuidString.prefix(6))"), daemon = try Daemon(root: home)
        try daemon.start()
        daemon.clients.standIn(helpers: apps)
        let client = try RPCClient(socket: home.appendingPathComponent("kelp.sock").path)
        rig.app.daemon.use(client)
        rig.app.listen(client)
        defer {
            all.turn(store, on: false)
            rig.window.orderOut(nil)
            rig.app.daemon.use(nil)
            daemon.stop()
            for made in [folder, apps, home] { try? FileManager.default.removeItem(at: made) }
        }
        all.added = [AddedExtension(id: store, name: "Vault", path: folder.path, source: fromStore ? store : nil)]
        #expect(try await waitFor(40) { all.running[store] != nil })
        let page = try #require(rig.place.open("chrome-extension://\(store)/o.html"))
        #expect(try await waitFor(40) { page.page.title == "o" })
        let script = """
            const said = [], port = chrome.runtime.connectNative('com.vault');
            await new Promise(done => {
                setTimeout(() => { said.push('silent'); done(); }, 20000);
                port.onMessage.addListener(m => {
                    said.push(m.heard.n + ' ' + m.from);
                    if (said.length === 2) done();
                });
                port.onDisconnect.addListener(() => { if (said.length < 2) said.push('ended'); done(); });
                port.postMessage({ n: 1 }); port.postMessage({ n: 2 });
            });
            const ended = new Promise(done => port.onDisconnect.addListener(() => done('ended')));
            if (said.length === 2) { port.postMessage('bye'); said.push(await ended); }
            const one = await chrome.runtime.sendNativeMessage('com.vault', 'é').then(m => m.heard, () => 'no app');
            const none = await chrome.runtime.sendNativeMessage('com.vault', 'bye').then(() => 'said', () => 'gone');
            return said.concat(one, none).join(', ');
            """
        let said = try await page.web.callAsyncJavaScript(script, contentWorld: .page) as? String
        let from = "chrome-extension://\(store)/"
        #expect(said == (fromStore ? "1 \(from), 2 \(from), ended, é, gone" : "ended, no app, gone"))
        guard fromStore else { return }

        // kelpd goes, and with it the helper: the port says so, though nothing more is sent.
        rig.app.connected = true
        _ = try await page.web.callAsyncJavaScript(
            """
            const port = globalThis.port = chrome.runtime.connectNative('com.vault');
            port.onDisconnect.addListener(() => { document.title = 'ended'; });
            await new Promise(done => { port.onMessage.addListener(done); port.postMessage({ n: 3 }); });
            """, contentWorld: .page)
        #expect(!all.helpers.isEmpty && page.web.title == "o")
        rig.app.connected = false
        #expect(try await waitFor { page.web.title == "ended" })
    }
}
