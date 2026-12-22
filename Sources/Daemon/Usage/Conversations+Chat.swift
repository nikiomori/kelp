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
        guard let file = conversationFile(of: session, live: live),
            let tail = ChatTail.read(file, count: limit * 16)
        else { return nil }
        let pages = ChatPages(roots: [session.cwd] + [session.workDir].compactMap { $0 })
        return ConversationTurns.chat(inTail: tail.data, cut: tail.cut, limit: limit, page: pages.page)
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

/// Finds the pages a chat used in its folders. Each is looked up once for one look at the conversation.
private final class ChatPages {
    private let roots: [String]
    private var found: [String: SessionConversation.Page?] = [:]

    init(roots: [String]) { self.roots = roots }

    func page(_ touch: SessionHook.PageTouch) -> SessionConversation.Page? {
        let key = touch.file ?? touch.service ?? ""
        let known = found[key] ?? Artifacts.page(of: touch, roots: roots)
        found[key] = .some(known)
        return known.map { .init(target: $0.target, title: $0.title, doing: touch.doing) }
    }
}

/// One watched chat's file. Which file a Codex has open takes a process listing, so it is asked every 10 s, while the
/// file itself is looked at each time.
final class ChatFile: Sendable {
    private let reader: WorkReader
    private var conversations: Conversations { reader.usage.conversations }
    private let found = OSAllocatedUnfairLock<(file: URL, at: Date)?>(initialState: nil)

    init(_ reader: WorkReader) { self.reader = reader }

    /// Pushes the version of the file whenever it changes: twice a second here, every 3 s from a host.
    func topic(_ key: String, _ offloads: Slots) -> Watches.Topic {
        Watches.Topic { [self] _ in
            guard let live = reader.live[key] else {   // ended: its file changes no more
                return (Watches.line(ConversationEvent(session: key, version: "ended")), nil)
            }
            do {
                let version = try await offloads.run { self.version(of: live) }
                let next: TimeInterval = conversations.host(of: live.snapshot) == nil ? 0.5 : 3
                return (Watches.line(ConversationEvent(session: key, version: version)), next)
            } catch {   // the daemon is stopping
                return (nil, nil)
            }
        }
    }

    private func version(of live: LiveSession) -> String {
        let session = live.snapshot
        if let remote = conversations.host(of: session) { return conversations.remoteVersion(of: live, on: remote) }
        guard let file = file(of: session, live) else { return live.asksSomething ? "asks" : "" }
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
