import Agents
import Core
import Foundation

/// What the command an agent runs has printed so far, for the chat view.
extension LiveSession {
    /// The command the agent itself runs now. nil for one of a subagent's.
    var runningNow: AgentCommand? {
        state.withLock { st in
            guard st.record.status == .working else { return nil }
            return st.commands.last { $0.outcome == nil && st.commandAgents[$0.id] == nil }
        }
    }

    /// That command, with the last lines it printed.
    func printing() -> ConversationEvent.Running? {
        guard let command = runningNow else { return nil }
        let session = snapshot
        guard session.agent == Session.claudeAgent, let transcript = transcriptPath else {
            return .init(since: command.started)
        }
        let temporary = session.env?["CLAUDE_CODE_TMPDIR"] ?? "/private/tmp"
        let tasks = CommandOutputFile.folder(transcript: URL(fileURLWithPath: transcript), temporary: temporary)
        let file = CommandOutputFile.find(in: tasks, since: command.started)
        return .init(
            since: command.started, lines: file.flatMap { Data(tail: 4096, of: $0) }.map(CommandOutputFile.lines))
    }
}

/// Claude Code sends what a command prints to a file, kept only while the command runs unless it goes to the
/// background. Where that is isn't documented: when it moves, the chat shows the time alone.
enum CommandOutputFile {
    static func folder(transcript: URL, temporary: String) -> URL {
        URL(fileURLWithPath: temporary).appendingPathComponent("claude-\(getuid())")
            .appendingPathComponent(transcript.deletingLastPathComponent().lastPathComponent)
            .appendingPathComponent(transcript.deletingPathExtension().lastPathComponent)
            .appendingPathComponent("tasks")
    }

    /// The one file begun since the command was.
    /// Limit: nothing in it names its command, so with two (another command beside it) none is taken, not a guess.
    static func find(in folder: URL, since: Date) -> URL? {
        let begun = FileManager.default.items(in: folder).filter { file in
            var info = stat()   // of a link, itself: a subagent's is one to its transcript
            guard file.pathExtension == "output", lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG
            else { return false }
            let created = Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9
            return created >= since.timeIntervalSince1970
        }
        return begun.count == 1 ? begun[0] : nil
    }

    static let shown = 3

    /// The last lines with something in them, as a terminal would show them: without colours, and of a line written
    /// over (a progress bar) what it says now.
    static func lines(_ tail: Data) -> [String] {
        StatusDetector.stripANSI(String(decoding: tail, as: UTF8.self)).split(whereSeparator: {
            $0 == "\n" || $0 == "\r\n"
        })
        .compactMap { line in
            let now = line.split(separator: "\r").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return now.isEmpty ? nil : String(now.prefix(200))
        }
        .suffix(shown)
    }
}
