import Agents
import Core
import CorePhone
import CryptoKit
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// A chat shown to others by a link: what the link opens, what it never does, and what ends it.

private let relay = "http://127.0.0.1:9/"   // nothing answers there: a link needs only the address

/// A daemon with one pi chat, whose conversation has a prompt, a command and an answer, and Phone on.
private struct Shared {
    let session: Session, d: Daemon, c: RPCClient
    var bridge: PhoneBridge { d.sessions.phone }

    static func made() async throws -> Shared {
        let file = tmp().appendingPathComponent("chat.jsonl")
        let lines = [
            #"{"role":"user","content":"Add a retry"}"#,
            #"{"role":"assistant","content":[{"type":"toolCall","name":"bash","arguments":{"command":"echo SECRET"}}]}"#,
            #"{"role":"assistant","content":[{"type":"text","text":"Retries wait 1, 2, then 4 s."}]}"#
        ]
        try Data(lines.map { #"{"type":"message","message":\#($0)}"# }.joined(separator: "\n").utf8).write(to: file)
        let pi = AgentManifest(
            id: "pi", name: "pi", command: "/bin/sh", args: ["-c", "exec sleep 600", "pi", "--session", file.path])
        let menu = AgentManifest(id: "menu", name: "Menu", command: "/bin/cat")
        let w = try await world(agents: [pi, menu])
        let place = try await firstWorkspace(w)
        let session = try await w.c.call(SessionCreate(worktreeId: place.id, agent: "pi"))
        return Shared(session: session, d: w.d, c: w.c)
    }

    func phoneOn(at address: String = relay) async throws {
        _ = try await c.call(SettingsSet(key: SettingKeys.phoneRelay.key, value: .string(address)))
        try #require(try await waitFor { try await c.call(PhoneStatus()).relay == address })
    }

}

/// Someone who opens the link in a browser.
private func reader(_ link: String, _ daemon: Daemon) throws -> Phone {
    let parts = try #require(link.wholeMatch(of: /.+\/chat\.html#([\w-]{22})\.([\w-]{22})\.([\w-]{43})/))
    return Phone(bridge: daemon.sessions.phone, device: String(parts.2), key: try key(String(parts.3)))
}

@Test func aSharedLinkReadsOneChatAndNothingElse() async throws {
    let s = try await Shared.made()
    defer { s.d.stop() }
    await #expect(throws: RPCError.self, "Phone is off, so there is no address") {
        _ = try await s.c.call(PhoneShare(id: s.session.id, time: .day))
    }
    try await s.phoneOn()
    let made = try await s.c.call(PhoneShare(id: s.session.id, time: .day))
    #expect(abs(made.until.timeIntervalSinceNow - 86400) < 60 && made.link.hasPrefix(relay + "chat.html#"))
    let visitor = try reader(made.link, s.d)

    let read = try await visitor.ask("GET", "chat", n: 1)
    #expect(read.status == 200 && read.body?["title"]?.string == s.session.displayTitle)
    #expect(
        read.body?["turns"]?.array?.compactMap { $0["text"]?.string } == ["Add a retry", "Retries wait 1, 2, then 4 s."]
    )
    if case .object(let told)? = read.body { #expect(Set(told.keys) == ["title", "turns", "conversation"]) }
    let seen = try #require(read.body?["conversation"])
    #expect(try await visitor.ask("GET", "chat", .object(["seen": seen]), n: 1).body == .object(["same": .bool(true)]))

    for (method, path) in [
        ("GET", "agents"), ("GET", "agents/\(s.session.id)"), ("POST", "agents/\(s.session.id)/reply"),
        ("POST", "agents/\(s.session.id)/stop"), ("GET", "events"), ("POST", "pair"), ("POST", "unpair"),
        ("GET", "push/key"), ("POST", "chat"), ("GET", "projects/\(s.session.worktreeId ?? "")/files")
    ] {
        #expect(try await visitor.ask(method, path, n: 2).status == -401, "\(method) \(path)")
    }
    for number in [0, -1, 1.5, 1e300] {
        let box = try PhoneSeal.seal(
            PhoneBridge.Ask(n: number, method: "GET", path: "chat", body: nil), about: "q", key: visitor.key)
        guard case .refused(401) = await s.bridge.admit(.init(id: "c", device: visitor.device, box: box)) else {
            Issue.record("took the number \(number)")
            continue
        }
    }
    let stranger = Phone(bridge: s.bridge, device: visitor.device, key: SymmetricKey(size: .bits256))
    #expect(try await stranger.ask("GET", "chat", n: 1).status == -401, "the link's id without its key")

    let other = try await s.c.call(SessionCreate(worktreeId: s.session.worktreeId, agent: "menu"))
    await #expect(throws: RPCError.self, "Kelp reads no conversation of this agent") {
        _ = try await s.c.call(PhoneShare(id: other.id, time: .hour))
    }
    let agent = Caller.session(s.session.id)
    try expectRows(
        s.d,
        [
            (agent, PhoneShare(id: s.session.id, time: .week), false, "an agent can't open its own chat to others"),
            (agent, PhoneUnshare(id: s.session.id), false, "nor close it"),
            (agent, WatchStart(.shares), false, "nor see what is shared"),
            (.user, PhoneShare(id: s.session.id, time: .week), true, "the user's own")
        ])
}

/// Each way a link ends, and what outlives it: the reader is refused, and the chat is no longer listed as shared.
@Test func aSharedLinkEnds() async throws {
    let s = try await Shared.made()
    defer { s.d.stop() }
    try await s.phoneOn()
    let id = s.session.id
    func status(_ link: String) async throws -> Int { try await reader(link, s.d).ask("GET", "chat", n: 1).status }
    func share() async throws -> String { try await s.c.call(PhoneShare(id: id, time: .week)).link }

    let first = try await share(), second = try await share()
    #expect(try await status(first) == -401, "a new link replaces the old")
    #expect(try await status(second) == 200)
    #expect(await s.bridge.sharedChats().map(\.session) == [id])
    let account = PhoneBridge.Share.account(try reader(second, s.d).device)
    #expect(try Keychain.find(account) != nil)
    _ = try await s.c.call(PhoneUnshare(id: id))
    #expect(try await status(second) == -401, "stopped")
    #expect(try Keychain.find(account) == nil)
    #expect(await s.bridge.sharedChats().isEmpty)

    // Closed with its tab: Undo within the minute brings the link back with the chat.
    let third = try await share()
    _ = try await s.c.call(SessionHold(id: id))
    #expect(try await status(third) == -401)
    _ = try await s.c.call(SessionUnhold(id: id))
    #expect(try await status(third) == 200)

    // Another address: links made for the old one stay dead, also when the setting goes back.
    try await s.phoneOn(at: "http://127.0.0.1:10/")
    #expect(try await waitFor { await s.bridge.shares.isEmpty })
    try await s.phoneOn()
    #expect(try await status(third) == -401)

    let fourth = try await share()
    _ = try await s.c.call(SessionKill(id: id))
    #expect(try await waitFor { await s.bridge.shares.isEmpty }, "the chat ended")
    #expect(try await status(fourth) == -401)
}

/// A link works on after Kelp's service restarts, until its time.
@Test func aSharedLinkOutlivesARestartButNotItsTime() async throws {
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let file = tmp().appendingPathComponent("chat.jsonl")
    try Data(#"{"type":"message","message":{"role":"user","content":"Add a retry"}}"#.utf8).write(to: file)
    let chat = Session(
        cwd: root.path, command: "pi", agent: "pi", status: .paused, argv: ["pi", "--session", file.path])
    try d.store.save(chat)
    _ = try await c.call(SettingsSet(key: SettingKeys.phoneRelay.key, value: .string(relay)))
    try #require(try await waitFor { try await c.call(PhoneStatus()).address != nil })
    let link = try await c.call(PhoneShare(id: chat.id, time: .hour)).link
    d.stop()

    let again = try await restarted(root)
    defer { again.stop() }
    #expect(try await waitFor { await again.sessions.phone.sharedChats().map(\.session) == [chat.id] })
    #expect(try await reader(link, again).ask("GET", "chat", n: 1).status == 200)
    again.stop()

    let kept = try again.store.daemonState(PhoneBridge.Share.key, as: [String: PhoneBridge.Share].self)
    let over = try #require(kept).mapValues { share in
        PhoneBridge.Share(session: share.session, until: Date(timeIntervalSinceNow: -1), place: share.place)
    }
    try again.store.setDaemonState(PhoneBridge.Share.key, over)
    let last = try await restarted(root)
    defer { last.stop() }
    try #require(try await waitFor { try await client(root).call(PhoneStatus()).address != nil })
    #expect(try await reader(link, last).ask("GET", "chat", n: 1).status == -401)
    #expect(await last.sessions.phone.sharedChats().isEmpty)
}
