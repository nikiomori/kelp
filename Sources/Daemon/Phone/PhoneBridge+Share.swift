import AgentData
import Core
import CorePhone
import CryptoKit
import Foundation

// A chat shown to others by a link. Whoever has the link reads what was asked and answered in that one chat, in a
// browser (`chat.html`), and nothing else: a reader's call can only be the chat's own read, so no phone's path is
// within its reach. The link's fragment carries the key, as a pairing link's does, so the relay reads none of it.

extension PhoneBridge {
    /// What the daemon keeps of a shared chat, in `daemonState` under "phone.shares", by the link's id. The key is in
    /// the keychain instead. `place` is where the link opens (`Way.place`).
    struct Share: Codable, Equatable {
        var session: String, until: Date, place: String
        static let key = "phone.shares"
        static func account(_ link: String) -> String { "phone.share.\(link)" }
    }
    /// A read of a shared chat. Readers who ask within `fresh` seconds of its start share it, so a link that many
    /// people open costs the Mac one read of the file, not one each.
    struct SharedRead {
        var began: Date, turns: Task<[JSONValue]?, Never>
        static let fresh: TimeInterval = 3
    }

    /// Makes the chat's link. The one it had stops working.
    func share(_ id: String, for time: ShareTime) throws -> PhoneShare.Result {
        guard let way, let mac = record?.mac, let address else {
            throw RPCError.invalidParams(failure ?? "Turn on Settings › Phone first: the link opens at its address.")
        }
        guard let session = session(id), PhoneAgent.shown(session), Session.readsTurns(of: session.agent) else {
            throw RPCError.invalidParams("Kelp can't show this chat's conversation.")
        }
        let key = PhoneSeal.random(32).base64URL, link = PhoneSeal.random(16).base64URL
        let share = Share(session: id, until: Date().addingTimeInterval(time.seconds), place: way.place)
        try Keychain.set(key, account: Share.account(link))
        do { try keep(shares.filter { $0.value.session != id }.merging([link: share]) { $1 }) } catch {
            Keychain.delete(Share.account(link))
            throw error
        }
        return .init(link: "\(address)/chat.html#\(mac).\(link).\(key)", until: share.until)
    }

    func unshare(_ id: String) throws { try keep(shares.filter { $0.value.session != id }) }

    /// The chats a link shows now.
    func sharedChats() -> [SharedChat] {
        endSharesOfClosed()
        return shares.values.filter(isOpen).map { SharedChat(session: $0.session, until: $0.until) }
            .sorted { $0.session < $1.session }
    }

    /// Takes up the links made before this daemon started. Those made for another address are dead, and end here: a
    /// chat mustn't start to show again when the setting goes back.
    func loadShares(at place: String?) {
        guard
            let kept = Log.session.attempt(
                "reading the shared chats", { try store.daemonState(Share.key, as: [String: Share].self) })
        else { return }
        shares = kept ?? [:]
        endShares { $0.place != place }
        watches?.touched(.init(topic: .shares, key: ""), tag: UUID().uuidString)
    }

    /// Ends the links whose time is over or whose chat is closed. A chat closed a moment ago, which Undo can still
    /// bring back, isn't readable meanwhile (`isOpen`), and keeps its link until it ends.
    func endSharesOfClosed() {
        endShares { share in share.until <= Date() || session(share.session).map(PhoneAgent.shown) != true }
    }

    private func endShares(where ended: (Share) -> Bool) {
        let left = shares.filter { !ended($0.value) }
        guard left.count != shares.count else { return }
        Log.session.attempt("ending a shared chat") { try keep(left) }
    }

    /// Whether a reader may read the chat now. It is asked at every call, so nothing that failed to be written down or
    /// cleaned up leaves a chat open.
    private func isOpen(_ share: Share) -> Bool {
        share.until > Date() && share.place == way?.place && !live.holds.contains(share.session)
            && session(share.session).map(PhoneAgent.shown) == true
    }

    /// Writes the links down, then takes them on, and forgets the keys of those that ended.
    private func keep(_ next: [String: Share]) throws {
        try store.setDaemonState(Share.key, next)
        let ended = shares.keys.filter { next[$0] == nil }
        shares = next
        for link in ended { Keychain.delete(Share.account(link)) }
        sharedReads = sharedReads.filter { id, _ in next.values.contains { $0.session == id } }
        watches?.touched(.init(topic: .shares, key: ""), tag: UUID().uuidString)
    }

    // MARK: A reader's call

    /// Checks a call sealed with a link's key. Its number isn't checked for repeats, as a phone's is: many readers
    /// share the key, each with a clock of its own, and a repeated read only gets an answer its sender can't open.
    func admit(_ box: String, reading share: Share, link: String) -> Admitted {
        guard isOpen(share) else { return .refused(401) }
        do {
            guard let key = try Keychain.find(Share.account(link)).flatMap(Data.init(base64URL:)).map(SymmetricKey.init)
            else { return .refused(401) }
            let ask: Ask = try PhoneSeal.open(box, about: "q", key: key)
            guard PhoneDevice.isNumber(ask.n), ask.method == "GET", ask.path == "chat" else { return .refused(401) }
            return .ask(ask, from: .reader(share), key: key)
        } catch { return .refused(401) }
    }

    /// The chat's name and what was asked and answered in it. The agent's steps are left out: a command and its output
    /// are where keys and tokens turn up most. `seen` is the fingerprint of what the reader shows, as in
    /// `conversationFields`.
    func read(_ share: Share, seen: String?) async -> Reply {
        guard let turns = await sharedTurns(of: share.session) else { return .failed(503, "The Mac is stopping.") }
        // Stopped, or closed, while the file was read.
        guard shares.values.contains(share), isOpen(share), let session = session(share.session) else {
            return .failed(401, "This chat is no longer shared.")
        }
        let fields: [String: JSONValue] = ["title": .string(session.displayTitle), "turns": .array(turns)]
        let print = String(UInt(bitPattern: fields.hashValue), radix: 36)
        if print == seen { return Reply(status: 200, body: .object(["same": .bool(true)])) }
        return Reply(status: 200, body: .object(fields.merging(["conversation": .string(print)]) { $1 }))
    }

    private func sharedTurns(of id: String) async -> [JSONValue]? {
        if let read = sharedReads[id], Date().timeIntervalSince(read.began) < SharedRead.fresh {
            return await read.turns.value
        }
        guard let session = session(id) else { return nil }
        let conversations = conversations, running = live[id]
        let turns = Task {
            await offloaded {
                conversations.phoneConversation(of: session, live: running).turns.filter { $0.role != .did }.map(
                    \.shown)
            }
        }
        sharedReads[id] = SharedRead(began: Date(), turns: turns)
        return await turns.value
    }
}
