import Foundation

/// The encodings a text file is read in (`files.decode`), by their registered names. Kelp writes UTF-8 alone.
public enum TextEncoding: String, Codable, Sendable, CaseIterable {
    case utf8 = "utf-8"
    case utf16LittleEndian = "utf-16le", utf16BigEndian = "utf-16be"
    case utf32LittleEndian = "utf-32le", utf32BigEndian = "utf-32be"
    case windowsCyrillic = "windows-1251", koi8 = "koi8-r", windowsLatin = "windows-1252"
    case shiftJIS = "shift_jis", gb18030

    /// A file's bytes as text.
    public struct Reading: Sendable, Equatable {
        public let text: String, encoding: TextEncoding
        /// Whether the text in the same encoding again gives the same bytes, so writing it as UTF-8 loses nothing.
        public let isWhole: Bool
    }

    /// Reads `data` as text: by the mark at its start, as UTF-8, or in the encoding its letters fit. Returns nil when
    /// it isn't text.
    public static func read(_ data: Data) -> Reading? {
        if let (encoding, mark) = marks.first(where: { data.starts(with: $0.mark) }) {
            let bytes = Data(data.dropFirst(mark.count))
            return encoding.reading(encoding.text(ofUnits: bytes), of: bytes)
        }
        if let text = String(data: data, encoding: .utf8) { return Reading(text: text, encoding: .utf8, isWhole: true) }
        guard !data.contains(0) else { return nil }
        if let text = damagedUTF8(data) { return utf8.reading(text, of: data) }
        guard let encoding = guess(data), let text = encoding.text(of: data) else { return nil }
        return encoding.reading(text, of: data)
    }

    /// The marks a file may start with. UTF-32's come first, as one of them begins with one of UTF-16's.
    private static let marks: [(encoding: TextEncoding, mark: [UInt8])] = [
        (.utf32LittleEndian, [0xFF, 0xFE, 0, 0]), (.utf32BigEndian, [0, 0, 0xFE, 0xFF]),
        (.utf16LittleEndian, [0xFF, 0xFE]), (.utf16BigEndian, [0xFE, 0xFF])
    ]

    /// The encoding as Foundation numbers it. The two it has no name for are Core Foundation's numbers for them
    /// (`kCFStringEncodingKOI8_R`, `kCFStringEncodingGB_18030_2000`) with the top bit set, as Foundation takes those.
    private var foundation: String.Encoding {
        switch self {
        case .utf8: .utf8
        case .utf16LittleEndian: .utf16LittleEndian
        case .utf16BigEndian: .utf16BigEndian
        case .utf32LittleEndian: .utf32LittleEndian
        case .utf32BigEndian: .utf32BigEndian
        case .windowsCyrillic: .windowsCP1251
        case .windowsLatin: .windowsCP1252
        case .koi8: String.Encoding(rawValue: 0x8000_0A02)
        case .shiftJIS: .shiftJIS
        case .gb18030: String.Encoding(rawValue: 0x8000_0632)
        }
    }

    /// `text`, which `bytes` hold in this encoding. Returns nil when it is no text but a program's bytes: it has a NUL,
    /// or over one in twenty of its characters is a control character or couldn't be read.
    private func reading(_ text: String, of bytes: Data) -> Reading? {
        var count = 0, unreadable = 0
        for scalar in text.unicodeScalars {
            count += 1
            switch scalar.value {
            case 0: return nil
            case 0x01...0x08, 0x0B, 0x0E...0x1A, 0x1C...0x1F, 0x7F, 0xFFFD: unreadable += 1
            default: break
            }
        }
        guard unreadable * 20 <= count else { return nil }
        return Reading(text: text, encoding: self, isWhole: text.data(using: foundation) == bytes)
    }

    // MARK: with a mark

    private func text(ofUnits bytes: Data) -> String {
        switch self {
        case .utf32LittleEndian, .utf32BigEndian:
            Self.text(bytes, as: UTF32.self, isBig: self == .utf32BigEndian)
        default: Self.text(bytes, as: UTF16.self, isBig: self == .utf16BigEndian)
        }
    }

    /// The text of UTF-16 or UTF-32 with U+FFFD for what is no character. Foundation refuses the whole of such a text,
    /// and a file with one bad character still opens to read.
    private static func text<Codec: Unicode.Encoding>(_ bytes: Data, as codec: Codec.Type, isBig: Bool) -> String
    where Codec.CodeUnit: BitwiseCopyable {
        let size = MemoryLayout<Codec.CodeUnit>.size
        let units: [Codec.CodeUnit] = bytes.withUnsafeBytes { raw in
            (0..<raw.count / size).map { index -> Codec.CodeUnit in
                let unit = raw.loadUnaligned(fromByteOffset: index * size, as: Codec.CodeUnit.self)
                return isBig ? unit.bigEndian : unit.littleEndian
            }
        }
        // Bytes left over at the end are a character cut short.
        return String(decoding: units, as: codec) + (bytes.count.isMultiple(of: size) ? "" : "\u{FFFD}")
    }

    // MARK: without one

    /// The text of a file that is UTF-8 but for a few bytes, such as a log cut in the middle of a letter. Read in
    /// another encoding, every letter in it would be wrong.
    private static func damagedUTF8(_ data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        var letters = 0, bad = 0
        for scalar in text.unicodeScalars where !scalar.isASCII {
            if scalar == "\u{FFFD}" { bad += 1 } else { letters += 1 }
        }
        return bad * 4 < letters ? text : nil
    }

    /// The text of `bytes` in this encoding, with U+FFFD for a byte that is no character in it.
    private func text(of bytes: Data) -> String? {
        if let text = String(data: bytes, encoding: foundation) { return text }
        var text: NSString?
        _ = NSString.stringEncoding(
            for: bytes, encodingOptions: Self.options([self], lossy: true), convertedString: &text,
            usedLossyConversion: nil)
        return text.map { $0 as String }
    }

    /// The encoding the letters of a file without a mark fit. What reads as Russian is told first (`russian`), because
    /// the system's detector takes KOI8-R, and Windows Cyrillic in capitals, for other languages. It tells the rest.
    /// Limit: an encoding that isn't listed (Central European, Korean, DOS Cyrillic) is taken for one that is, and the
    /// file shows wrong letters. A word or two alone may be taken for another language's as well.
    private static func guess(_ data: Data) -> TextEncoding? {
        let part = sample(of: data)
        // Windows Cyrillic is the likelier of the two, so it takes a near tie.
        let windows = russian(part, in: .windowsCyrillic) + 0.2, koi = russian(part, in: .koi8)
        if max(windows, koi) > 0 { return windows >= koi ? .windowsCyrillic : .koi8 }
        let likely: [TextEncoding] = [.windowsCyrillic, .koi8, .shiftJIS, .gb18030, .windowsLatin]
        let found = NSString.stringEncoding(
            for: part, encodingOptions: options(likely, lossy: false), convertedString: nil, usedLossyConversion: nil)
        return likely.first { $0.foundation.rawValue == found }
    }

    private static func options(
        _ encodings: [TextEncoding], lossy: Bool
    ) -> [StringEncodingDetectionOptionsKey: Any] {
        [
            .suggestedEncodingsKey: encodings.map { NSNumber(value: $0.foundation.rawValue) },
            .useOnlySuggestedEncodingsKey: true, .allowLossyKey: lossy
        ]
    }

    /// The part of a big file that is looked at, from the first byte that isn't ASCII, which the file's start may have
    /// none of. It ends at a space, a comma or a line break: a character cut in half fits no encoding, and no byte
    /// below 0x30 is half of one.
    private static func sample(of data: Data) -> Data {
        let most = 1 << 15
        guard data.count > most, let first = data.firstIndex(where: { $0 >= 0x80 }) else { return data }
        let rest = data[first...], part = rest.prefix(most)
        guard part.count < rest.count, let end = part.lastIndex(where: { $0 < 0x30 }) else { return Data(rest) }
        return Data(part[..<end])
    }

    /// How much `bytes` read as Russian in this encoding, on average for a character that isn't ASCII: 1 for a letter
    /// Russian is full of, less for a rare one, and -3 in a word nobody writes (with letters of two alphabets, a sign,
    /// or a capital in its middle). Above 0 it is Russian. A lone letter is no word: "×" is one in Windows Cyrillic.
    private static func russian(_ bytes: Data, in encoding: TextEncoding) -> Double {
        guard let text = String(data: bytes, encoding: encoding.foundation) else { return -.infinity }
        var total = 0.0, count = 0, words = 0
        for word in text.split(whereSeparator: { ($0.isASCII && !$0.isLetter) || signs.contains($0) }) {
            let others = Double(word.filter { !$0.isASCII }.count)
            guard others > 0 else { continue }
            count += Int(others)
            let small = word.lowercased(), isCapitals = word == word.uppercased()
            let worths = small.compactMap { worth[$0] }
            guard worths.count == small.count, isCapitals || word.dropFirst() == small.dropFirst() else {
                total -= 3 * others
                continue
            }
            total += worths.reduce(0, +)
            guard worths.count > 1 else { continue }
            words += 1
            // A word in small letters is one in capitals in the other encoding, and small letters are likelier.
            if isCapitals { total -= 0.2 * others }
        }
        return words > 0 ? total / Double(count) : -.infinity
    }

    /// The signs Russian text has between its words.
    private static let signs = Set<Character>("№«»—–…“”„’·\u{A0}")
    /// What each letter says for a text being Russian, by how often Russian has it, and Ukrainian's and Belarusian's.
    private static let worth: [Character: Double] = {
        let groups: [(letters: String, worth: Double)] = [
            ("оеаинтсрвл", 1), ("кмдпуяыьгзё", 0), ("бчйхжшюцщэфъіїєґў", -2)
        ]
        return groups.reduce(into: [:]) { out, group in for letter in group.letters { out[letter] = group.worth } }
    }()
}
