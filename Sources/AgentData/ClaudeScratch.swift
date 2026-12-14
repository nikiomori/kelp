import Core
import Foundation
import os

/// The folders Claude Code gives its chats for temporary files. They are in `/private/tmp/claude-<uid>`: newer versions
/// name each by a number that only the chat's transcript mentions, older ones by the project and the chat's id.
public enum ClaudeScratch {
    public struct Folder: Sendable {
        public var path: String, transcript: URL
        /// When the chat last said something.
        public var spoke: Date
        /// The chat's title, or nil when its transcript has none. In a long one the title can stand past what
        /// `ClaudeHistory.parse` reads of its start and end.
        public var title: String? {
            let read = ClaudeHistory.parse(transcript)?.title ?? ""
            return read.isEmpty ? ClaudeScratch.value("aiTitle", in: transcript) : read
        }
    }

    /// The scratch folders of the conversations kept in `projects` (folders of `~/.claude/projects`). `temp` is the
    /// Mac's `/private/tmp`. A chat resumed under a new id names its old folder too, and then the newest transcript
    /// stands for it.
    public static func folders(of projects: [URL], in temp: String) -> [Folder] {
        let home = temp + "/claude-\(getuid())", fm = FileManager.default
        var found: [String: Folder] = [:]
        for project in projects {
            for transcript in fm.items(in: project) where transcript.pathExtension == "jsonl" {
                let id = transcript.deletingPathExtension().lastPathComponent
                let at = fm.modified(transcript.path) ?? .distantPast
                for path in [named(in: transcript), "\(home)/\(project.lastPathComponent)/\(id)"].compactMap({ $0 }) {
                    // The transcript is only a file someone wrote: what it names counts only as a folder of Claude
                    // Code's own, two levels down, with every link resolved.
                    guard Paths.real(path) == path,
                        Paths.relative(path, to: home)?.split(separator: "/").count == 2,
                        found[path].map({ $0.spoke < at }) ?? true
                    else { continue }
                    found[path] = Folder(path: path, transcript: transcript, spoke: at)
                }
            }
        }
        return found.values.sorted { $0.path < $1.path }
    }

    /// The folder a transcript says is its chat's own. The key stands in the transcript's own JSON. A chat that only
    /// talks about another's folder has the path in a string, where the quotes around the key are escaped, so it isn't
    /// taken for the owner.
    static func named(in transcript: URL) -> String? {
        value("scratchpadDirectory", in: transcript).flatMap {
            $0.hasSuffix("/scratchpad") ? String($0.dropLast("/scratchpad".count)) : nil
        }
    }

    /// The first text under `key` near the transcript's start.
    /// Limit: it isn't found past the first megabyte, and a text with a quote in it ends there.
    private static func value(_ key: String, in transcript: URL) -> String? {
        guard let file = FileHandle(forReadingAtPath: transcript.path) else { return nil }
        defer { file.closeQuietly() }
        let log = Logger.kelp("history")
        guard let head = log.attempt("reading a chat", { try file.read(upToCount: 1 << 20) ?? Data() }),
            let start = head.range(of: Data("\"\(key)\":\"".utf8)),
            let end = head[start.upperBound...].firstIndex(of: UInt8(ascii: "\""))
        else { return nil }
        return String(decoding: head[start.upperBound..<end], as: UTF8.self)
    }
}
