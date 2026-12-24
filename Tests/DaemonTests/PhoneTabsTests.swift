import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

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
}
