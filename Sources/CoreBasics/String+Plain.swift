import Foundation

extension String {
    /// The text as one plain line, for a file's name or what a program says on its way into a prompt, a tab's title or
    /// a notification: control characters (a newline, a return, an escape) become spaces, and the invisible marks that
    /// turn the text's direction (U+200E, U+200F, U+202A–U+202E, U+2066–U+2069) go. So it can't press Return in an
    /// agent's prompt, or make a title read other than it is.
    public var plainLine: String {
        String(
            String.UnicodeScalarView(
                unicodeScalars.compactMap { scalar -> Unicode.Scalar? in
                    switch scalar.value {
                    case 0..<0x20, 0x7F...0x9F: " "
                    case 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: nil
                    default: scalar
                    }
                }))
    }

    /// The text without what nobody can see in it, for words the user reads before an agent gets them: control
    /// characters (a tab and a new line stay), the marks that turn the text's direction, and characters without a shape
    /// (zero-width spaces, tags, variation selectors). What joins letters and emoji stays.
    public var visible: String {
        String(
            String.UnicodeScalarView(
                unicodeScalars.filter { scalar in
                    switch scalar.value {
                    case 0x09, 0x0A, 0x200C, 0x200D, 0xFE0F: true
                    default:
                        scalar.properties.generalCategory != .control
                            && !scalar.properties.isDefaultIgnorableCodePoint
                    }
                }))
    }
}

extension String {
    /// Reads the text a C call wrote into `buffer`, up to its NUL, because `String(cString:)` on an array is
    /// deprecated.
    package init(cBuffer buffer: [CChar]) {
        self.init(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

extension String {
    /// The entries of git's `-z` output, split at each NUL byte. Byte by byte: a split by Character weighs every
    /// grapheme, and was 7× slower on a status of 8,500 untracked files.
    package func nulFields() -> [Substring] { utf8.split(separator: 0).map { Substring($0) } }
}
