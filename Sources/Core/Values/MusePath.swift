/// The "@" before a picture's path or address that a message to Muse starts with. Without it Muse opens the picture, and
/// when it can't, as none is there or it is too large, it keeps the whole message in its field and says nothing.
public enum MusePath {
    public static func marked(_ words: String) -> String {
        words.replacing(start.regex, with: "@", maxReplacements: 1)
    }

    /// A message in Muse's file as it was written. The marks of the pictures it came with are before the words.
    public static func unmarked(_ message: String) -> String {
        let start = message.prefixMatch(of: pictures.regex)?.range.upperBound ?? message.startIndex
        let words = String(message[start...].dropFirst())
        return marked(words) == message[start...] ? message[..<start] + words : message
    }

    private static let start = HeldRegex(
        /^\s*(?=(?:"[^"\n]*|(?:\\.|[^\\\s"])*)\.(?:png|jpe?g|gif|webp|bmp)\b)(?="?(?:https?:\/)?\/)/.ignoresCase())
    private static let pictures = HeldRegex(/(?:\[Image #\d+\]\s*)*/)
}
