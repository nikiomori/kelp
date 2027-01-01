import Foundation
import Testing

@testable import Core
@testable import Daemon
@testable import DaemonTestKit

/// A tab `kelp open` makes is the asking session's: the daemon names it from the caller it knows, and names none for a
/// caller that has no session of its own.
@Test(
    arguments: [
        ("0B9E8D7C-1A2B-4C3D-8E9F-001122334455", "0B9E8D7C-1A2B-4C3D-8E9F-001122334455"),
        (nil, nil),   // the user, from a shell outside Kelp
        (Callers.ownProgram, nil),
        (Callers.unknown, nil),
        (Callers.detached, nil),
        (Caller.typed + "terminal", nil)   // typed by an agent into a terminal, which isn't a chat
    ] as [(String?, String?)])
func aTabIsOpenedForTheAskingSession(origin: String?, by: String?) {
    #expect(UIOpen.asker(origin) == by)
}

/// The asker travels with the relayed request, as a field of its own.
@Test func theRelayedOpenNamesItsAsker() throws {
    var event = UIEvent(UIOpen(uri: "file:///x"))
    event.by = "chat"
    let line = try JSONDecoder().decode(JSONValue.self, from: Wire.line(RPCNotification(event)))
    #expect(line["params"] == .obj(["action": "open", "uri": "file:///x", "by": "chat"]))
}
