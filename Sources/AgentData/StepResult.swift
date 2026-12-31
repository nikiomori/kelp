import Core
import Foundation

/// What one tool call of a conversation came to, found by the call's id in the file its agent keeps. A prompt's
/// pictures are found by when it was sent.
public enum StepResult {
    /// Reads `url` from its end, further back until the call's result is in what was read. `folder` is where the agent
    /// works, for the files it names from there.
    public static func read(
        _ step: String, picture: Int?, in url: URL, folder: String? = nil
    ) -> SessionStepResult.Output? {
        var back = 1 << 20
        while true {
            guard let (tail, whole) = ChatLines.read(url, count: back) else { return nil }
            // oh-my-pi keeps pictures as files of their own, beside its folder of sessions.
            let blobs = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("blobs")
            let found = read(step, picture: picture, inTail: tail, blobs: blobs) { path in
                text(at: path.hasPrefix("/") ? path : (folder ?? "/") + "/" + path)
            }
            if let found { return found }
            guard !whole, back < ChatTail.most else { return nil }
            back = min(back * 4, ChatTail.most)
        }
    }

    /// What a file holds now: "" for one that isn't there, nil for one that can't be read or is over a megabyte.
    private static func text(at path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        guard let data = Data(tail: 1 << 20, of: url), data.count < 1 << 20 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Does the same with the last bytes of a conversation that were read elsewhere. An edit nothing came of yet has
    /// the lines it would change, and `file` gives what a file it would write holds now.
    public static func read(
        _ step: String, picture: Int?, inTail data: Data, blobs: URL? = nil, file: (String) -> String? = { _ in nil }
    ) -> SessionStepResult.Output? {
        let id = Data("\"\(step)\"".utf8)
        var patch: String?, asked: [String]?, command: String?, found: SessionStepResult.Output?
        for line in JSONL.lines(data) where line.range(of: id) != nil {
            guard let entry = JSONL.object(line) else { continue }
            if picture == nil, command == nil { command = WorkLog.command(of: step, in: line) }
            if let payload = entry["payload"] as? [String: Any], payload["call_id"] as? String == step {
                if let output = payload["output"] {
                    found = made(output, picture: picture)
                } else {
                    patch = patchText(payload)
                    let script = payload["input"] as? String
                    asked = (patch ?? script.flatMap(WorkLog.patch)).flatMap(AskedEdit.lines(ofPatch:))
                }
            } else if entry["timestamp"] as? String == step, let picture {
                let message = (entry["message"] ?? entry["payload"]) as? [String: Any]
                let content = JSONL.sentAmid(entry) ?? message?["content"]
                if let prompt = made(content, picture: picture, blobs: blobs) { found = prompt }
            } else if let message = entry["message"] as? [String: Any], message["toolCallId"] as? String == step {
                found = made(message["content"], picture: picture, blobs: blobs)
                let lines = WorkLog.piDiff(message)
                if !lines.isEmpty { found?.lines = lines }
            } else if let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]],
                let result = content.first(where: { $0["tool_use_id"] as? String == step })
            {
                found = made(result["content"], picture: picture)
                let detail = entry["toolUseResult"] as? [String: Any]
                if let hunks = detail?["structuredPatch"] as? [[String: Any]], !hunks.isEmpty {
                    found?.lines = hunks.flatMap { $0["lines"] as? [String] ?? [] }
                }
            } else if let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]],
                let call = content.first(where: { $0["id"] as? String == step }),
                let args = (call["input"] ?? call["arguments"]) as? [String: Any]
            {
                asked = AskedEdit.lines(args, file: file)
            }
        }
        guard picture == nil else { return found }
        if let patch { found?.lines = lines(ofPatch: patch) }
        if found == nil, asked?.isEmpty == false || command != nil { found = .init(lines: asked) }
        found?.command = command.map(cut)
        return found
    }

    private static func made(_ content: Any?, picture: Int?, blobs: URL? = nil) -> SessionStepResult.Output? {
        let blocks = content as? [[String: Any]] ?? []
        if let picture {
            let pictures = blocks.filter { ["image", "input_image"].contains($0["type"] as? String) }
            return pictures.indices.contains(picture) ? bytes(pictures[picture], blobs).map { .init(picture: $0) } : nil
        }
        let words = content as? String ?? blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        // Older rollouts wrap what a command printed in JSON.
        let text = JSONL.object(Data(words.utf8))?["output"] as? String ?? words
        return .init(text: cut(text.trimmingCharacters(in: .newlines)))
    }

    /// Claude Code keeps a picture as `source.data`, Codex as a data: link, pi as `data`, and oh-my-pi names a file.
    private static func bytes(_ block: [String: Any], _ blobs: URL?) -> Data? {
        let link = (block["image_url"] as? String)?.split(separator: ",", maxSplits: 1).last.map(String.init)
        let data = (block["source"] as? [String: Any])?["data"] as? String ?? link ?? block["data"] as? String
        if let name = data?.wholeMatch(of: /blob:sha256:([0-9a-f]{64})/)?.1 {
            return blobs.flatMap { FileManager.default.contents(atPath: $0.appendingPathComponent(String(name)).path) }
        }
        return data.flatMap { Data(base64Encoded: $0) }
    }

    private static func patchText(_ payload: [String: Any]) -> String? {
        let raw = payload["arguments"] ?? payload["input"]
        let args = (raw as? String).flatMap { JSONL.object(Data($0.utf8)) }
        let text =
            args?["input"] as? String ?? args?["patch"] as? String ?? WorkLog.patch(inShell: args) ?? raw as? String
        return text?.hasPrefix("*** Begin Patch") == true ? text : nil
    }

    private static func lines(ofPatch patch: String) -> [String] {
        patch.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter {
            !["*** Begin Patch", "*** End Patch", ""].contains($0) && !$0.hasPrefix("@@")
        }
    }

    private static func cut(_ text: String) -> String {
        guard text.count > SessionStepResult.longest else { return text }
        let half = SessionStepResult.longest / 2
        return text.prefix(half) + "\n…\n" + text.suffix(half)
    }
}
