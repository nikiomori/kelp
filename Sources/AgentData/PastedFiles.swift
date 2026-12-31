import Core
import Foundation

/// A long message that an agent keeps in a file beside its chat's, which has only that file's name. The chat has the
/// words in its place, as the person sent them.
/// Limit: on a host the file isn't read, and the name stays. Of more than a megabyte the start is shown.
enum PastedFiles {
    /// Copilot's, from 20 KB on, in `files` beside its events.
    private static let copilots = HeldRegex(/<pasted_content file="[^">]*?(paste-\d+\.txt)"[^>]*> ?/)
    /// oh-my-pi's, of more than 2000 lines, in `<chat>/local` beside `<chat>.jsonl`.
    private static let omps = HeldRegex(/local:\/\/(paste-\d+\.md) ?/)
    private static let named = Data("local://paste-".utf8)

    static func words(ofCopilots sent: String, in chat: URL) -> String {
        guard sent.contains("<pasted_content ") else { return sent }
        return words(sent, copilots, from: chat.deletingLastPathComponent().appendingPathComponent("files"))
    }

    /// The lines of an oh-my-pi's chat with the words in them. Any other chat's are as they were.
    static func whole(_ lines: Data, of chat: URL) -> Data {
        let folder = chat.deletingPathExtension().appendingPathComponent("local")
        guard FileManager.default.fileExists(atPath: folder.path), lines.range(of: named) != nil else { return lines }
        return JSONL.lines(lines).reduce(into: Data()) { all, line in
            guard line.range(of: named) != nil, var entry = JSONL.object(line),
                var message = entry["message"] as? [String: Any], message["role"] as? String == "user",
                let blocks = message["content"] as? [[String: Any]]
            else { return all += line + [10] }
            message["content"] = blocks.map { block in
                (block["text"] as? String).map { ChatLines.text(words($0, omps, from: folder)) } ?? block
            }
            entry["message"] = message
            all += ChatLines.data([entry])
        }
    }

    private static func words(_ sent: String, _ name: HeldRegex<(Substring, Substring)>, from folder: URL) -> String {
        sent.replacing(name.regex) { found in
            let kept = Data(head: 1 << 20, of: folder.appendingPathComponent(String(found.1)))
            return kept.map { String(decoding: $0, as: UTF8.self) + "\n" } ?? String(found.1)
        }
    }
}
