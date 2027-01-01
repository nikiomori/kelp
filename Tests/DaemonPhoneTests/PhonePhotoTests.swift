import Agents
import Core
import CorePhone
import CryptoKit
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// A photo from the phone: it comes in parts, each a call under the size limit, and the last one saves it and types its
// path into the agent.

/// The page's part (phone/js/api.js `photoPart`), sealed as the phone sends it, stays under a call's limit.
@Test func aPhotosPartFitsInOneCall() throws {
    let phone = Phone(bridge: try Daemon(root: tmp()).sessions.phone, key: SymmetricKey(size: .bits256))
    let data = Data(repeating: 0xAB, count: 48 << 10).base64URL
    let body: JSONValue = .object([
        "upload": .string("abcdefghijkl"), "part": .int(999), "parts": .int(999), "data": .string(data)
    ])
    let sent = try phone.sent("POST", "agents/\(UUID().uuidString)/photo", body, n: 9_007_199_254_740_991)
    let call = try JSONEncoder().encode([
        "mac": String(repeating: "m", count: 22), "device": phone.device, "box": sent.box
    ])
    #expect(call.count < PhoneHTTP.bodyLimit)
}

/// The parts make the photo, in order; its path is typed as a paste where the program takes pastes, else as text.
/// A part out of turn or a file that isn't a JPEG types nothing.
@Test(arguments: [false, true]) func aPhotoIsSavedAndItsPathTypedIntoTheAgent(pastes: Bool) async throws {
    let script = (pastes ? #"printf '\e[?2004h'; "# : "") + "stty -icanon -echo; echo ready; cat -v"
    let p = try daemon(agents: [
        AgentManifest(id: "echo", name: "Echo", command: "/bin/bash", args: ["-c", script])
    ])
    defer { p.d.stop() }
    _ = try await p.c.call(SettingsSet(key: SettingKeys.phoneRelay.key, value: .string("http://127.0.0.1:9/")))
    #expect(try await waitFor { try await p.c.call(PhoneStatus()).relay != nil })
    let link = try #require(try await p.c.call(PhonePair()).link)
    let invitation = Phone(
        bridge: p.d.sessions.phone, key: try key(String(try #require(link.split(separator: ".").last))))
    var n = Double(Int64(Date().timeIntervalSince1970 * 1000) * 4096)
    let phone = try await invitation.paired("Phone", n: n)
    let s = try await p.c.call(SessionCreate(cwd: p.root.path, agent: "echo"))
    // Not before its terminal stopped echoing: the path would show twice, as typed and as `cat` prints it.
    #expect(try await waitFor { try await p.c.call(SessionRead(id: s.id)).contains("ready") })
    if pastes { #expect(try await waitFor(5) { p.d.sessions.existing(s.id)?.takesPastes == true }) }

    func part(_ upload: String, _ part: Int, of parts: Int, _ data: Data) async throws -> Int {
        n += 1
        let sent: JSONValue = .object([
            "upload": .string(upload), "part": .int(part), "parts": .int(parts), "data": .string(data.base64URL)
        ])
        return try await phone.ask("POST", "agents/\(s.id)/photo", sent, n: n).status
    }
    let photo = Data([0xFF, 0xD8, 0xFF]) + Data((0..<120_000).map { UInt8($0 % 251) })
    let size = 48 << 10
    let parts = stride(from: 0, to: photo.count, by: size).map { photo[$0..<min($0 + size, photo.count)] }
    #expect(try await part("a", 1, of: 3, Data(parts[1])) == 400, "a part before the first")
    #expect(try await part("a", 0, of: 3, Data(parts[0])) == 204)
    #expect(try await part("a", 2, of: 3, Data(parts[2])) == 400, "a part skipped")
    #expect(try await part("b", 0, of: 1, Data("not a picture".utf8)) == 400, "not a JPEG")
    for (i, data) in parts.enumerated() { #expect(try await part("c", i, of: parts.count, Data(data)) == 204) }

    var screen = ""
    #expect(
        try await waitFor(5) {
            screen = try await p.c.call(SessionRead(id: s.id))
            return screen.contains(".jpg ")
        })
    let path = try #require(screen.firstMatch(of: /\/\S+\/kelp-\w{8}\.jpg/)).output
    #expect(FileManager.default.contents(atPath: String(path)) == photo)
    #expect(screen.contains("^[[200~") == pastes && screen.components(separatedBy: ".jpg").count == 2)
}
