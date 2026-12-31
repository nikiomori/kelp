import Foundation

/// What a model's provider answers when it doesn't take a request, as agents print it.
public enum ProviderError {
    /// `printed` without the JSON some agents leave around its words, `429: {"error":{"message":"Too many requests"}}`,
    /// or the brackets Qwen Code does: `[API Error: 429 Too many requests]`.
    public static func words(_ printed: String) -> String {
        let printed = printed.replacing(/\ raw-http-request=.+/, with: "")   // where oh-my-pi keeps what it asked
        if let inside = printed.wholeMatch(of: /(?s)\[API Error: (.+)\]/) { return words(String(inside.1)) }
        guard let start = printed.firstIndex(of: "{") else { return printed }
        let rest = printed[start...]
        guard let message = message(in: rest), !message.isEmpty else { return printed }
        return (printed[..<start] + message).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `reason` says that the conversation has more in it than the model reads, in the words of the providers
    /// and of the agents that say it their own way.
    public static func isTooLong(_ reason: String) -> Bool {
        let reason = reason.lowercased()
        return [
            "prompt is too long", "prompt length", "input is too long", "context length", "context_length",
            "context window", "context limit", "input token count", "input tokens exceed"
        ].contains(where: reason.contains)
    }

    private static func message(in text: Substring) -> String? {
        // The whole of it, or its first line: oh-my-pi prints the provider's own answer once more on the next.
        let ends = [text.lastIndex(of: "}"), text.prefix { $0 != "\n" }.lastIndex(of: "}")].compactMap { $0 }
        guard let answer = ends.lazy.map({ json(text[...$0]) }).first(where: { $0.string == nil }) else {
            // A long one is cut short.
            return text.firstMatch(of: /"message"\s*:\s*("(?:[^"\\]|\\.)*")/).flatMap { json($0.1).string }
        }
        let error = answer["error"] ?? answer
        // A router's own message says only that the provider behind it failed.
        if let raw = error["metadata"]?["raw"]?.string {
            let words = words(raw)
            if !words.contains("{") { return words }
        }
        let said = error["message"] ?? error["detail"] ?? answer["message"] ?? error
        return said.string.map(words)
    }

    /// `text` read as JSON, or as it is when it's something else.
    private static func json(_ text: Substring) -> JSONValue {
        do { return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) } catch {
            return .string(String(text))
        }
    }
}
