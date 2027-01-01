import Agents
import Core
import CorePhone
import CryptoKit
import Foundation
import ImageIO
import TestSupport
import Testing
import UniformTypeIdentifiers

@testable import Daemon

/// The phone seals its pairing call under the invitation key and its later calls under its device key.
struct Phone {
    let bridge: PhoneBridge
    var device = PhoneSeal.random(16).base64URL
    var key: SymmetricKey
    func sent(_ method: String, _ path: String, _ body: JSONValue? = nil, n: Double) throws -> PhoneBridge.Sent {
        let ask = PhoneBridge.Ask(n: n, method: method, path: path, body: body)
        return PhoneBridge.Sent(id: "c", device: device, box: try PhoneSeal.seal(ask, about: "q", key: key))
    }
    func paired(_ name: String, n: Double) async throws -> Phone {
        var phone = self
        phone.key = SymmetricKey(size: .bits256)
        let mine = phone.key.withUnsafeBytes { Data($0).base64URL }
        let reply = try await ask("POST", "pair", .object(["name": .string(name), "key": .string(mine)]), n: n)
        try #require(reply == PhoneBridge.Reply(status: 200, body: .object(["rekeyed": .bool(true)])))
        return phone
    }

    /// The call's answer, or the status it was refused with.
    func ask(_ method: String, _ path: String, _ body: JSONValue? = nil, n: Double) async throws -> PhoneBridge.Reply {
        switch await bridge.admit(try sent(method, path, body, n: n)) {
        case .refused(let status): return PhoneBridge.Reply(status: -status)
        case .answer(let box): return try PhoneSeal.open(box, about: "r\(Int64(n))", key: key)
        case .events: return PhoneBridge.Reply(status: 200)
        case .ask(let ask, let asking, _): return await bridge.answer(ask, from: asking)
        }
    }
}

func key(_ text: String) throws -> SymmetricKey { SymmetricKey(data: try #require(Data(base64URL: text))) }

func json(_ text: String) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

/// The page of a phone with a chat open: it asks with what it shows, and takes what changed.
final class PhonePage {
    let bridge: PhoneBridge, id: String
    private(set) var turns: [JSONValue] = [], answer: [String: JSONValue] = [:]
    /// How often it got the whole conversation.
    private(set) var wholes = 0
    var shown: [String] { turns.compactMap { $0["text"]?.string } }

    init(_ bridge: PhoneBridge, _ id: String) { (self.bridge, self.id) = (bridge, id) }

    func ask(wait: TimeInterval = 1) async throws {
        answer = try #require(await bridge.liveFields(of: id, seen: answer["conversation"]?.string, wait: wait))
        if let all = answer["turns"]?.array { (turns, wholes) = (all, wholes + 1) }
        if answer["changed"] != nil { turns = Self.taking(answer, turns) }
    }
    /// Asks until it shows `words`.
    func shows(_ words: [String]) async throws -> Bool {
        try await waitFor(10) {
            try await ask()
            return shown == words
        }
    }

    /// `turns` with what an answer says changed, as app.js takes it.
    static func taking(_ answer: [String: JSONValue], _ turns: [JSONValue]) -> [JSONValue] {
        var turns = Array(turns.dropFirst(answer["skip"]?.int ?? 0).prefix(answer["count"]?.int ?? 0))
        for one in answer["changed"]?.array?.compactMap(\.array) ?? [] {
            let place = one[0].int ?? 0
            var turn = one[1]
            if one.count == 3, case .object(var fields) = turns[place], let from = one[2].int {
                let kept = String(decoding: Array((fields["text"]?.string ?? "").utf16.prefix(from)), as: UTF16.self)
                fields["text"] = .string(kept + (turn.string ?? ""))
                turn = .object(fields)
            }
            if place < turns.count { turns[place] = turn } else { turns.append(turn) }
        }
        return turns
    }
}

/// A phone paired with a Mac whose Claude Code is `claude`, else a `cat`, which prints back what is typed into it, after
/// a line that stands for the first screen. With `branch` the chat works in a workspace of its own on it, at `folder`.
final class PairedChat {
    let w: World, id: String, phone: Phone, folder: String
    private var n: Double
    init(branch: String? = nil, claude: AgentManifest? = nil) async throws {
        w = try await world(agents: [
            claude
                ?? AgentManifest(
                    id: "claude", name: "Claude Code", command: "/bin/zsh", args: ["-c", "echo ready; cat"])
        ])
        _ = try await w.c.call(SettingsSet(key: SettingKeys.phoneRelay.key, value: .string("http://127.0.0.1:9/")))
        let client = w.c
        #expect(try await waitFor { try await client.call(PhoneStatus()).relay != nil })
        let link = try #require(try await w.c.call(PhonePair()).link)
        n = Double(Int64(Date().timeIntervalSince1970 * 1000) * 4096)
        let invitation = Phone(
            bridge: w.d.sessions.phone, key: try key(String(try #require(link.split(separator: ".").last))))
        phone = try await invitation.paired("Phone", n: n)
        if let branch {
            let made = try await workspace(w, branch)
            folder = made.path
            id = try await w.c.call(SessionCreate(worktreeId: made.id, agent: "claude")).id
        } else {
            folder = w.root.path
            id = try await w.c.call(SessionCreate(cwd: folder, agent: "claude")).id
        }
    }
    func post(_ what: String, _ body: JSONValue) async throws -> PhoneBridge.Reply {
        n += 1
        return try await phone.ask("POST", "agents/\(id)/\(what)", body, n: n)
    }
    func get(_ what: String, _ body: JSONValue? = nil) async throws -> PhoneBridge.Reply {
        n += 1
        return try await phone.ask("GET", "agents/\(id)/\(what)", body, n: n)
    }
    func shown() async throws -> JSONValue? { try await read().body }
    func read(_ sent: JSONValue? = nil) async throws -> PhoneBridge.Reply {
        n += 1
        return try await phone.ask("GET", "agents/\(id)", sent, n: n)
    }
    func held() async throws -> [String]? { try await w.c.call(SessionList()).first { $0.id == id }?.next }
    func say(_ state: String) async throws {
        _ = try await w.c.call(SessionReport(id: id, state: state))
        let (client, id) = (w.c, id)
        #expect(
            try await waitFor {
                try await client.call(SessionList()).first { $0.id == id }?.status.rawValue == state
            })
    }
    func screen(has words: String) async throws -> Bool {
        let (client, id) = (w.c, id)
        return try await waitFor(10) { try await client.call(SessionRead(id: id)).contains(words) }
    }
}

/// A picture turned on its side as a phone's photo is, or one that can be seen through. A large one of these is noise,
/// which weighs all its bytes.
func writePicture(to url: URL, _ type: UTType, _ size: [Int] = [6, 4], isClear: Bool = false) throws {
    let alpha: CGImageAlphaInfo = isClear ? .premultipliedLast : .noneSkipLast
    let drawn = try #require(
        CGContext(
            data: nil, width: size[0], height: size[1], bitsPerComponent: 8, bytesPerRow: 4 * size[0],
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alpha.rawValue))
    if isClear, let bytes = drawn.data { arc4random_buf(bytes, 4 * size[0] * size[1]) }
    let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    let turned = isClear ? [:] : [kCGImagePropertyOrientation: 6]
    CGImageDestinationAddImage(file, try #require(drawn.makeImage()), turned as CFDictionary)
    #expect(CGImageDestinationFinalize(file))
}

final class EventBox: @unchecked Sendable {
    private let l = NSLock()
    private var events: [(String, JSONValue)] = []
    func add(_ m: String, _ p: JSONValue) { l.withLock { events.append((m, p)) } }
    func last(_ m: String) -> JSONValue? { l.withLock { events.last { $0.0 == m }?.1 } }
}
