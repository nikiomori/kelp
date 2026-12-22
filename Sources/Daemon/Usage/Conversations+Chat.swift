import AgentData
import Core
import Foundation
import os

/// The conversation as Kelp's chat view shows it (`session.conversation`), and when its file changed.
extension Conversations {
    /// Reads the end of `session`'s conversation: enough of the file for `limit` bytes of text, since what the tools
    /// printed fills most of it.
    /// Limit: from a host only its last megabyte is read, so there is nothing earlier to ask for.
    func chat(of session: Session, live: LiveSession?, limit: Int?) -> SessionConversation.Conversation? {
        guard [Session.claudeAgent, Session.codexAgent].contains(session.agent) else { return nil }
        let limit = min(max(limit ?? 64 << 10, 1 << 10), 4 << 20)
        if let remote = host(of: session) {
            return remoteTail(of: session, on: remote, live: live).map {
                ConversationTurns.chat(inTail: $0, cut: false, limit: limit)
            }
        }
        guard let file = conversationFile(of: session, live: live), let tail = Data(tail: limit * 16, of: file) else {
            return nil
        }
        return ConversationTurns.chat(inTail: tail, cut: tail.count >= limit * 16, limit: limit)
    }

    /// Something that changes whenever the end of a conversation on a host does.
    fileprivate func remoteVersion(of live: LiveSession, on remote: RemoteHost) -> String {
        let session = live.snapshot
        let sum =
            session.agent == Session.codexAgent
            ? remoteTail(of: session, on: remote, live: live, then: "cksum")
            : remoteConversation(of: session, on: remote, read: "wc -c")
        return sum.map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
    }
}

/// One watched chat's file. Which file a Codex has open takes a process listing, so it is asked every 10 s, while the
/// file itself is looked at each time.
final class ChatFile: Sendable {
    private let conversations: Conversations
    private let found = OSAllocatedUnfairLock<(file: URL, at: Date)?>(initialState: nil)

    init(_ conversations: Conversations) { self.conversations = conversations }

    func version(of live: LiveSession) -> String {
        let session = live.snapshot
        if let remote = conversations.host(of: session) { return conversations.remoteVersion(of: live, on: remote) }
        guard let file = file(of: session, live) else { return "" }
        var info = stat()
        guard stat(file.path, &info) == 0 else { return "" }
        return "\(file.lastPathComponent) \(info.st_size)"
    }

    private func file(of session: Session, _ live: LiveSession) -> URL? {
        if session.agent == Session.codexAgent, let known = found.withLock({ $0 }), known.at.timeIntervalSinceNow > -10
        {
            return known.file
        }
        let file = conversations.conversationFile(of: session, live: live)
        found.withLock { $0 = file.map { ($0, Date()) } }
        return file
    }
}
