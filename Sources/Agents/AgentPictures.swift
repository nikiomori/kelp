import UniformTypeIdentifiers

/// What an agent takes of the pictures in a message. kelpd gives it a copy of one it would leave out, or that its
/// model's service would turn away, and only the paths of those past the number: its model opens these with the agent's
/// own tool, and the user isn't asked.
public struct PictureLimits: Sendable {
    public var kinds: Set<UTType> = [.png, .jpeg, .gif, .webP]
    /// The longest side, in pixels. Claude's API turns down a request with a longer one, and so all that come after it
    /// in the chat.
    public var side = 8000
    /// The heaviest file, in bytes, and how many pictures of one message.
    public var bytes = Int.max, count = Int.max
    /// Whether it finds a file by any name, or only by one of letters, digits, spaces and `. _ -`.
    public var takesAnyName = true
    /// Whether it opens each picture whose path is among the words, which then goes twice.
    public var opensPaths = false
}

extension PictureLimits {
    public static func of(_ agent: String?) -> PictureLimits { agent.flatMap { measured[$0] } ?? PictureLimits() }

    /// Measured on 2026-12-29 and 30 with the programs themselves: messages with up to 20 pictures, of eight kinds, up
    /// to 19 MB and 30,000 pixels, with signs in their names, to a model of our own that keeps what it is sent. Claude
    /// Code, Codex, Copilot, OpenCode and Kilo gave it all of them.
    private static let measured: [String: PictureLimits] = [
        // Crush 1.2.1. Its source has these two as `AllowedImageTypes` and `MaxAttachmentSize`.
        "crush": PictureLimits(kinds: [.png, .jpeg], bytes: 5 << 20),
        // Qwen Code 0.33.1: 10 MB, once written as text, which is a third more. It didn't find names with one of
        // ; & $ # ( [ ' ! {
        "qwen": PictureLimits(bytes: 7 << 20, takesAnyName: false),
        // oh-my-pi 19.8.15 sends its model the newest 5 of a chat, so it was given 5 and read 15 by their paths, 5 of
        // them at a time. It didn't find names with # or a no-break space.
        "omp": PictureLimits(count: 5, takesAnyName: false),
        // Grok 1.0.121 left out the eleventh and on. By their paths its model had all 20 at once.
        "grok": PictureLimits(count: 10),
        // Muse 1.5.5 leaves out a picture with a longer side and says nothing.
        "muse": PictureLimits(side: 6144),
        // fx 0.0.21: 5 MB, once written as text. A PNG over it goes as a small JPEG, any other not at all.
        "fx": PictureLimits(bytes: 15 << 18, opensPaths: true),
        // Hermes 0.23.1 takes the one at the start of a message. It didn't find names with % ! ; & $ # ' " ( [ {
        "hermes": PictureLimits(count: 1, takesAnyName: false)
    ]
}
