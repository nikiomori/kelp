import Agents
import Core
import CorePhone
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Agents Overview talked to from a phone (`overview.talk`): one chat with the Mac's, in a turn that is the user's.

private let fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])

/// A world with Phone on and a phone paired to it.
private func rig(talk: String) async throws -> (w: World, ask: (String, String, JSONValue?) async throws -> Reply) {
    let w = try await world(agents: [fake])
    _ = try w.d.settings.set(SettingKeys.overviewTalk.key, .string(talk))
    _ = try w.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    _ = try await w.c.call(SettingsSet(key: SettingKeys.phoneRelay.key, value: .string("http://127.0.0.1:9/")))
    #expect(try await waitFor { try await w.c.call(PhoneStatus()).relay != nil })
    let link = try #require(try await w.c.call(PhonePair()).link)
    let invitation = Phone(
        bridge: w.d.sessions.phone, key: try key(String(try #require(link.split(separator: ".").last))))
    var n = Double(Int64(Date().timeIntervalSince1970 * 1000) * 4096)
    let phone = try await invitation.paired("Phone", n: n)
    return (
        w,
        { method, path, body in
            n += 1
            return try await phone.ask(method, path, body, n: n)
        }
    )
}
private typealias Reply = PhoneBridge.Reply

@Test(arguments: [("off", false), ("everywhere", true)])
func aPhoneTalksToOverviewOnlyWhereTheUserLetsIt(talk: String, on: Bool) async throws {
    let r = try await rig(talk: talk)
    defer { r.w.d.stop() }
    #expect(try await r.ask("GET", "agents", nil).body?["overview"]?.bool == on)
    let sent = try await r.ask("POST", "overview", .object(["text": "what is stuck?"]))
    let chat = try r.w.d.store.overviewSession()
    #expect(sent.status == (on ? 200 : 403))
    #expect(sent.body?["id"]?.string == chat?.id && (chat != nil) == on)
    #expect(try await r.ask("POST", "overview", nil).status == 400)
}

/// It is the Mac's chat too, the phone knows it and the chats it started, and what a phone writes is the user's word.
@Test func overviewsChatIsOneOnThePhoneAndTheMac() async throws {
    let r = try await rig(talk: "everywhere"), d = r.w.d
    defer { d.stop() }
    let chat = try await r.w.c.call(OverviewSend(text: "hello"))
    #expect(try await r.ask("POST", "overview", .object(["text": "and docs?"])).body?["id"]?.string == chat.id)
    let live = try #require(d.sessions.existing(chat.id))
    let create = SessionCreate(worktreeId: try await firstWorkspace(r.w).id, agent: "fake")
    #expect(try await waitFor(10) { try await r.w.c.call(SessionRead(id: chat.id)).contains("and docs?") })
    func may() -> Bool { (try? d.allow(create, conn: -1, caller: .session(chat.id))) != nil }
    live.state.withLock { $0.kept.turnRights.reportSent() }
    #expect(!may())
    #expect(try await r.ask("POST", "agents/\(chat.id)/reply", .object(["text": "start it"])).status == 204)
    #expect(try await waitFor(10) { may() })

    var made = try await r.w.c.call(create)
    made.origin = chat.id
    let records = try [#require(live.snapshot), made].map {
        PhoneAgent.from($0, name: "", project: "", workspace: "")
    }
    #expect(records.map { $0["role"] ?? .null } == ["overview", .null])
    #expect(records[1]["origin"]?.string == chat.id)
}

/// A new line would answer the question it asks, so it waits, from a phone and from the Mac alike.
@Test func aLineToOverviewDoesntAnswerItsQuestion() async throws {
    let r = try await rig(talk: "phone")
    defer { r.w.d.stop() }
    let chat = try await r.w.c.call(OverviewSend(text: "fix the login"))
    let live = try #require(r.w.d.sessions.existing(chat.id))
    live.hook(.waiting, message: "webshop or docs?")
    let refused = try await r.ask("POST", "overview", .object(["text": "and the footer"]))
    #expect(refused.status == 403)
    #expect(try await r.w.c.call(SessionRead(id: chat.id)).contains("and the footer") == false)
    #expect(try await r.ask("POST", "agents/\(chat.id)/reply", .object(["text": "docs"])).status == 204)
}
