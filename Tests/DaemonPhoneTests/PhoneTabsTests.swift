import Core
import CorePhone
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// The browser's tabs on a phone: which leave the Mac, and a link the phone sends.

private func ask(_ w: World, _ method: String, _ body: JSONValue? = nil) async -> PhoneBridge.Reply {
    await w.d.sessions.phone.answer(PhoneBridge.Ask(n: 1, method: method, path: "tabs", body: body), from: "phone")
}
private func tab(_ address: String, _ more: [String: JSONValue] = [:]) -> JSONValue {
    .object(["address": .string(address), "title": "T", "pinned": .bool(false)].merging(more) { $1 })
}

/// The list says whether there is a browser to show. Kept in another way than this one knows, no tab is told of.
@Test func aPhoneGetsTheTabsOnlyAsTheyAreKnown() async throws {
    let w = try await world(agents: [])
    defer { w.d.stop() }
    let list = PhoneBridge.Ask(n: 1, method: "GET", path: "agents", body: nil)
    #expect(await w.d.sessions.phone.answer(list, from: "phone").body?["tabs"] == .bool(false))
    #expect(await ask(w, "GET").body == .object(["spaces": .array([])]))

    let store = w.d.sessions.store
    func keep(_ space: [String: JSONValue]) throws {
        try store.setUIState(StateKeys.browserSpaces, .object(["spaces": .array([.object(space)])]))
    }
    try keep(["name": "Home", "tabs": .object(["pages": .array([tab("https://a.example/x")])])])
    #expect(await w.d.sessions.phone.answer(list, from: "phone").body?["tabs"] == .bool(true))
    let page = JSONValue.object(["title": "T", "url": "https://a.example/x"])
    #expect(
        await ask(w, "GET").body
            == .object([
                "spaces": .array([.object(["name": "Home", "pinned": .array([]), "open": .array([page])])])
            ]))
    // Turned off, the browser is gone from the phone too.
    _ = try w.d.settings.set(SettingKeys.disabledExtensions.key, .array(["kelp.browser"]))
    #expect(await w.d.sessions.phone.answer(list, from: "phone").body?["tabs"] == .bool(false))
    #expect(await ask(w, "GET").body == .object(["spaces": .array([])]))
    _ = try w.d.settings.set(SettingKeys.disabledExtensions.key, .array([]))
    try keep(["name": "Home", "locks": "yes", "tabs": .object(["pages": .array([tab("https://a.example/x")])])])
    let unread = await ask(w, "GET")
    #expect(unread.status == 500 && unread.body?["spaces"] == nil)
}

/// A link goes to Kelp's window and to nobody else, and only a web page's address does.
@Test func aPhonesLinkGoesToTheWindow() async throws {
    let w = try await world(agents: [])
    defer { w.d.stop() }
    let link = JSONValue.object(["url": "https://a.example/x"])
    #expect(await ask(w, "POST", link).status == 503, "no window to open it")
    let window = EventBox(), outsider = EventBox(), other = try client(w.root)
    w.c.onNotification = { window.add($0, $1) }
    other.onNotification = { outsider.add($0, $1) }
    _ = try await w.c.call("ui.publish", .obj(["state": .obj([:])]))   // this client is Kelp's window
    for bad in ["file:///etc/passwd", "javascript:alert(1)", "kelp://run", "https://", "words", ""] {
        #expect(await ask(w, "POST", .object(["url": .string(bad)])).status == 400, "\(bad)")
    }
    #expect(await ask(w, "POST", link).status == 204)
    #expect(try await waitFor { window.last(PhoneLinkEvent.name)?["url"] == "https://a.example/x" })
    #expect(outsider.last(PhoneLinkEvent.name) == nil)

    let long = "https://a.example/?q=" + String(repeating: "a", count: 9000)   // as long as a sign-in's can be
    #expect(await ask(w, "POST", .object(["url": .string(long)])).status == 204)
    #expect(try await waitFor { window.last(PhoneLinkEvent.name)?["url"]?.string == long })
    let longer = await ask(w, "POST", .object(["url": .string(long + long + String(repeating: "b", count: 65_536))]))
    #expect(longer.status == 400 && longer.body?["error"]?.string?.contains("too long") == true)
    _ = try w.d.settings.set(SettingKeys.disabledExtensions.key, .array(["kelp.browser"]))
    #expect(await ask(w, "POST", link).status == 503, "nothing opens it")
}

/// What a phone can't open itself, or mustn't know, isn't in its list. A long address is.
@Test func aPhoneGetsOnlyWhatItCanOpen() throws {
    let long = "https://a.example/" + String(repeating: "a", count: 9000)
    let pages = [
        "http://localhost:3000/", "http://127.0.0.1:8080/a", "http://app.localhost/", "http://[::1]:5173/",
        "https://me:secret@a.example/", "https://me@a.example/", long, "http://192.168.1.4/"
    ].map { tab($0) }
    let kept = JSONValue.object([
        "spaces": .array([.object(["name": "Home", "tabs": .object(["pages": .array(pages)])])])
    ])
    #expect(try PhoneTabs(kept).spaces.first?.open.map(\.url) == [long, "http://192.168.1.4/"])
}

/// However many tabs there are, and however long their addresses, what goes to a phone fits through a relay.
@Test(arguments: [(900, 20), (300, 60_000)]) func aPhonesListFitsThroughARelay(tabs: Int, long: Int) throws {
    let pages = (0..<tabs).map { tab("https://a.example/\($0)?" + String(repeating: "a", count: long)) }
    let half = JSONValue.object(["name": "Home", "tabs": .object(["pages": .array(pages)])])
    let sent = try PhoneTabs(.object(["spaces": .array([half, half])]))
    let count = sent.spaces.flatMap(\.open).count
    #expect(count > 0 && count <= 500)
    #expect(try JSONEncoder().encode(sent).count < 1_500_000)
}
