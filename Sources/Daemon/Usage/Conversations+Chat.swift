import AgentData
import Agents
import Core
import Foundation
import os

/// The conversation as Kelp's chat view shows it (`session.conversation`), and when its file changed.
extension Conversations {
    /// Reads the end of `session`'s conversation: enough of the file for `limit` bytes of text, since what the tools
    /// printed fills most of it.
    /// Limit: from a host only its last megabyte is read, so there is nothing earlier to ask for.
    func chat(of session: Session, live: LiveSession?, limit: Int?) -> SessionConversation.Conversation? {
        guard Session.readsTurns(of: session.agent) else { return nil }
        let limit = min(max(limit ?? 64 << 10, 1 << 10), 4 << 20)
        if let remote = host(of: session) {
            return remoteTail(of: session, on: remote, live: live).map {
                ConversationTurns.chat(inTail: $0, cut: false, limit: limit)
            }
        }
        let pages = ChatPages(roots: [session.cwd] + [session.workDir].compactMap { $0 })
        func read(_ file: URL?) -> SessionConversation.Conversation? {
            guard let file, let chat = chats.chat(in: file, limit: limit, page: pages.page) else { return nil }
            guard session.agent == Session.codexAgent else { return chat }
            var whole = SubagentTranscript.codexEnds(chat, parent: file, atWork: Set((session.subagents ?? [:]).keys))
            if let goal = CodexGoal.open(in: file)?.aim {
                whole.aims = ChatAims(plan: chat.aims?.plan ?? [], goal: goal)
            }
            return whole
        }
        let chat = read(chatFile(of: session, live: live))
        guard chat?.turns.isEmpty != false, hasOneBefore(session, live) else { return chat }
        return read(chatFile(of: session, live: nil)) ?? chat
    }

    /// Whether the conversation of `session`'s agent, when there is nothing in it, is one it began since its last turn
    /// (/clear). Till something is said there the one before is the chat's, which a wake opens too.
    func hasOneBefore(_ session: Session, _ live: LiveSession?) -> Bool {
        live.map { $0.turnStarted == nil } == true && Self.named(session) != nil
    }

    /// Something that changes whenever the end of a conversation on a host does.
    fileprivate func remoteVersion(of live: LiveSession, on remote: RemoteHost) -> String {
        let session = live.snapshot
        let sum =
            session.agent == Session.claudeAgent
            ? remoteConversation(of: session, on: remote, read: "wc -c")
            : remoteTail(of: session, on: remote, live: live, then: "cksum")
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
        return known.map { .init(item: $0.item, doing: touch.doing) }
    }
}

/// One watched chat's file. Which one a Codex, an oh-my-pi, an Antigravity or a Copilot has open takes a process
/// listing, so it is asked every 10 s (while there is none, every 2 s and as the agent's status changes: a turn over
/// sooner has made it), and at once of an agent started again, which may be in another. The file itself is looked at
/// each time.
final class ChatFile: Sendable {
    private let reader: WorkReader
    private var conversations: Conversations { reader.usage.conversations }
    private let found = OSAllocatedUnfairLock<
        (file: URL?, status: AgentStatus, pid: Int32, told: String?, at: Date)?
    >(initialState: nil)

    init(_ reader: WorkReader) { self.reader = reader }

    /// Pushes the version of the file whenever it changes: twice a second here, five times
    /// while the agent works, every 3 s from a host.
    func topic(_ key: String, _ offloads: Slots) -> Watches.Topic {
        Watches.Topic { [self] _ in
            guard let live = reader.live[key] else {   // ended: its file changes no more
                return (Watches.line(ConversationEvent(session: key, version: "ended")), nil)
            }
            do {
                let stopped = live.state.withLock(\.stoppedWords)
                let version = try await offloads.run { self.version(of: live) } + (stopped > 0 ? " \(stopped)" : "")
                let session = live.snapshot, here = conversations.host(of: session) == nil
                let next: TimeInterval = here ? (session.status == .working ? 0.2 : 0.5) : 3
                let isDrawn = DrawnWords.agents.contains(session.agent ?? "")
                let said = isDrawn ? try await offloads.run { try live.said.texts(of: live) } : live.saying
                let (running, failing) = try await offloads.run {
                    (live.printing(), try live.failing.look(at: live, said: said.last))
                }
                var event = ConversationEvent(session: key, version: version, saying: said.last, running: running)
                event.earlier = said.count > 1 ? said.dropLast() : nil
                event.drawn = isDrawn && !said.isEmpty ? true : nil
                event.failing = failing
                return (Watches.line(event), next)
            } catch {   // the daemon is stopping
                return (nil, nil)
            }
        }
    }

    private func version(of live: LiveSession) -> String {
        let session = live.snapshot
        if let remote = conversations.host(of: session) { return conversations.remoteVersion(of: live, on: remote) }
        // One opened again may ask before it goes on, with a file from before.
        let asks =
            !live.asksTheUser ? "" : live.signsIn ? "signs in" : session.choices == nil ? "asks" : "asks in the chat"
        // With nothing said there's no file yet, and what it runs with is on its screen, which some draw bit by bit. An
        // agent started again may run with something else, and its file doesn't say so.
        var read = file(of: session, live).map(Self.version) ?? ""
        if read.isEmpty, live.startedUp {
            read = "started \(AgentTuning(agent: session.agent).flatMap { live.setupOnScreen(of: $0) } as Any)"
        }
        let files = conversations.tuning(of: session)
        if let setup = files.flatMap({ live.setup($0, nil, said: .distantPast) }) { read += " \(setup)" }
        return read + asks + (live.startedUp ? "" : " starts")
    }

    static func version(of file: URL) -> String {
        // A database's newest rows are in its WAL, which is written over from its start.
        let beside =
            file.pathExtension == "db"
            ? file.path + "-wal"
            : ChatLines.planMode(beside: file)?.path ?? CodexGoal.database(beside: file).map { $0.path + "-wal" }
        let parts = [file.path] + [beside].compactMap(\.self)
        let sizes = parts.compactMap { path -> String? in
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            return parts.count == 1
                ? "\(info.st_size)" : "\(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        }
        return sizes.isEmpty ? "" : ([file.lastPathComponent + (file.fragment ?? "")] + sizes).joined(separator: " ")
    }

    func file(of session: Session, _ live: LiveSession) -> URL? {
        let told = live.transcriptPath
        // Grok notes which it has open.
        if ![Session.claudeAgent, "grok"].contains(session.agent), let known = found.withLock({ $0 }),
            known.pid == session.pid, known.told == told, known.file != nil || known.status == session.status,
            known.at.timeIntervalSinceNow > (known.file == nil ? -2 : -10)
        {
            return known.file
        }
        let file = conversations.chatFile(of: session, live: live)
        found.withLock { $0 = (file, session.status, session.pid, told, Date()) }
        return file
    }
}

extension Conversations {
    /// The transcript of an agent that `session`'s started.
    func helper(_ id: String, of session: Session?, live: LiveSession?) -> URL? {
        guard let session, let parent = live.flatMap(transcript(of:)) ?? chatFile(of: session, live: live) else {
            return nil
        }
        return switch session.agent {
        case let agent where Self.keepsHelpers.contains(agent) || agent == "grok":
            SubagentTranscript.helperFile(parent: parent, id: id)
        case "opencode", "kilo": OpenCodeChat.helper(id, of: parent)
        case "crush": CrushChat.helper(id, of: parent)
        case Session.codexAgent: SubagentTranscript.codexFile(parent: parent, id: id)
        default: SubagentTranscript.file(parent: parent, id: id)
        }
    }

    /// When the program of `session` began. What its agent left at work before is over.
    static func began(_ session: Session) -> Date {
        Date(timeIntervalSince1970: Double(Subprocess.started(session.pid) ?? 0) / 1_000_000)
    }

    /// A chat's agents that may be at work. Hermes notes which ended; oh-my-pi, Muse and fx don't say, so theirs are
    /// those whose files changed lately.
    /// Limit: one that ended without a word in the chat counts as at work for half an hour more.
    func helpers(of live: LiveSession) -> [String: URL] {
        let session = live.snapshot
        guard Self.keepsHelpers.contains(session.agent), let parent = chatFile(of: session, live: live) else {
            return [:]
        }
        let since = session.agent == "hermes" ? Self.began(session) : Date(timeIntervalSinceNow: -1800)
        return SubagentTranscript.helperFiles(parent: parent, since: since)
    }
    private static let keepsHelpers: Set<String?> = ["omp", "muse", "fx", "hermes"]
}
