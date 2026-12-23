import Core
import Foundation
import Testing

@testable import Daemon

// A chat's menu on the phone, and its terminal.

/// A phone renames a chat, marks it unread, and closes it; then its row is gone.
@Test func aPhoneManagesAChat() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    let (client, id) = (f.w.c, f.id)
    func record() async throws -> Session? { try await client.call(SessionList()).first { $0.id == id } }
    #expect(try await f.post("rename", .object([:])).status == 400)
    #expect(try await f.post("rename", .object(["title": "Order\nemails"])).status == 204)
    let renamed = try await record()
    #expect(renamed?.title == "Order emails" && renamed?.titleManual == true)
    #expect(try await f.post("read", .null).status == 204)
    #expect(try await f.post("unread", .null).status == 204)
    #expect(try await record()?.unread == true)
    #expect(try await f.post("close", .null).status == 204)
    #expect(try await waitFor(10) { try await f.get("screen").status == 404 }, "a closed chat has no row")
}

/// A phone reads a chat's terminal, once until it changes, and types the keys it lacks into it.
@Test func aPhoneReadsATerminalAndTypesItsKeys() async throws {
    let f = try await PairedChat()
    defer { f.w.d.stop() }
    #expect(try await f.post("key", .object(["key": "ctrl-c"])).status == 400, "only the keys it is given")
    #expect(try await f.post("reply", .object(["text": "hello there"])).status == 204)
    #expect(try await f.screen(has: "hello there"))
    #expect(try await f.post("key", .object(["key": "up"])).status == 204)
    #expect(
        try await waitFor(10) { try await f.get("screen").body?["text"]?.string?.contains("^[[A") == true },
        "the arrow is typed as a terminal sends it")
    let shown = try await f.get("screen").body
    #expect(try await f.get("screen", .object(["seen": shown?["seen"] ?? .null])).body == .object(["same": true]))
}
