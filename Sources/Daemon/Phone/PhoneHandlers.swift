import Core
import CorePhone
import Foundation

// The phone.* methods are how Settings › Phone asks the bridge. They are closed to agents (not in
// `AgentRules.methods`), because a pairing link would let an agent answer its own questions.

extension PhoneStatus: AsyncHandled {
    func handle(_ phone: PhoneBridge) async throws -> PhoneState { await phone.state() }
}
extension PhoneCheck: AsyncHandled {
    func handle(_ phone: PhoneBridge) async throws -> PhoneState { await phone.check() }
}
extension PhonePair: AsyncHandled {
    func handle(_ phone: PhoneBridge) async throws -> PhoneState { try await phone.pair() }
}
extension PhoneUnpair: AsyncHandled {
    func handle(_ phone: PhoneBridge) async throws -> PhoneState { try await phone.unpair(device) }
}
extension PhoneShare: AsyncHandled {
    func handle(_ phone: PhoneBridge) async throws -> Result { try await phone.share(id, for: time) }
}
extension PhoneUnshare: AsyncHandled {
    func handle(_ phone: PhoneBridge) async throws -> Done {
        try await phone.unshare(id)
        return Done()
    }
}

extension Methods {
    static let phoneMethods: [any Answered.Type] = [
        PhoneStatus.self, PhoneCheck.self, PhonePair.self, PhoneUnpair.self, PhoneShare.self, PhoneUnshare.self,
        PhoneTranslated.self
    ]
}

extension PhoneBridge {
    /// What Settings › Phone shows, read every 2 s, or the shared chats, read again as the first link ends by itself.
    nonisolated func topic(_ topic: WatchTopic) -> Watches.Topic {
        Watches.Topic { [self] _ in
            guard topic == .shares else { return (Watches.line(PhoneEvent(state: await state())), 2) }
            let chats = await sharedChats(), next = chats.map(\.until.timeIntervalSinceNow).min()
            return (Watches.line(SharedChatsEvent(chats: chats)), next.map { $0 + 1 })
        }
    }
}
