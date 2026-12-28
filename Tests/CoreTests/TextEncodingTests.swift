import Foundation
import Testing

@testable import Core

/// `text` as a program that writes in this encoding saves it, with the mark at its start where it has one.
private func bytes(_ text: String, _ encoding: TextEncoding) throws -> Data {
    func named(_ encoding: CFStringEncodings) -> String.Encoding {
        .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }
    let (system, mark): (String.Encoding, [UInt8]) =
        switch encoding {
        case .utf8: (.utf8, [])
        case .utf16LittleEndian: (.utf16LittleEndian, [0xFF, 0xFE])
        case .utf16BigEndian: (.utf16BigEndian, [0xFE, 0xFF])
        case .utf32LittleEndian: (.utf32LittleEndian, [0xFF, 0xFE, 0, 0])
        case .utf32BigEndian: (.utf32BigEndian, [0, 0, 0xFE, 0xFF])
        case .windowsCyrillic: (.windowsCP1251, [])
        case .windowsLatin: (.windowsCP1252, [])
        case .koi8: (named(.KOI8_R), [])
        case .shiftJIS: (.shiftJIS, [])
        case .gb18030: (named(.GB_18030_2000), [])
        }
    return Data(mark) + (try #require(text.data(using: system)))
}

/// A file is read in the encoding it was written in, from a mark at its start or from its letters alone, short as it
/// is, and goes back to the same bytes.
@Test(
    arguments: [
        ("Привет\n", .windowsCyrillic), ("Привет\n", .koi8),
        ("Имя;Сумма\r\nИванов;100\r\n", .windowsCyrillic), ("Имя;Сумма\r\nИванов;100\r\n", .koi8),
        ("ИНН;КПП;СУММА\r\n7701;01;5\r\n", .windowsCyrillic),   // capitals only, which the system takes for Japanese
        ("// Считает сумму\nint main() {}\n", .windowsCyrillic), ("// Считает сумму\nint main() {}\n", .koi8),
        ("Договор № 5 — «Ромашка»\n", .windowsCyrillic), ("Назва;Ціна\nЇжак;5\n", .windowsCyrillic),
        ("Café crème\n", .windowsLatin), ("Größe;Straße\nMüller;5\n", .windowsLatin),
        ("Price: €5 – “quoted”\n", .windowsLatin),
        ("名前,値段\nりんご,100\n", .shiftJIS), ("商品コード,ソフト\n", .shiftJIS),
        ("姓名,价格\n苹果,5\n", .gb18030), ("你好,世界\n", .gb18030),
        ("Имя\tСумма\r\nИванов\t100\r\n", .utf16LittleEndian),   // Excel's Unicode Text
        ("Имя\tСумма\r\n", .utf16BigEndian), ("Привет 👋\n", .utf32LittleEndian), ("Привет 👋\n", .utf32BigEndian),
        ("Привет\n", .utf8), ("", .utf8), ("", .utf16LittleEndian)
    ] as [(String, TextEncoding)])
func aFileIsReadInTheEncodingItIsIn(text: String, encoding: TextEncoding) throws {
    let read = TextEncoding.read(try bytes(text, encoding))
    #expect(read == TextEncoding.Reading(text: text, encoding: encoding, isWhole: true))
}

/// A big file is judged by a part of it: from where its letters start, and never by half a character.
@Test(
    arguments: [
        ("Договор подписан, сумма указана\n", .windowsCyrillic), ("Договор подписан, сумма указана\n", .koi8),
        ("名前,値段\n", .shiftJIS), ("姓名,价格\n", .gb18030)
    ] as [(String, TextEncoding)])
func aBigFileIsJudgedByItsLetters(line: String, encoding: TextEncoding) throws {
    let text = String(repeating: "id,sum\n", count: 10_000) + String(repeating: line, count: 5_000)
    let read = try #require(TextEncoding.read(try bytes(text, encoding)))
    #expect(read.encoding == encoding && read.isWhole && read.text == text)
}

/// What a program wrote isn't text, whatever encoding would take its bytes.
@Test(
    arguments: [
        [0x4D, 0x5A, 0x90, 0x00, 0x03, 0x00, 0xFF, 0xFF],   // a NUL
        [0xFF, 0xFE, 0x00],   // UTF-16's mark, and then half a character
        [0xFF, 0xFE, 0x41, 0x00, 0x00, 0x00, 0x42, 0x00],   // a NUL in UTF-16
        [0x89, 0x01, 0x02, 0x03, 0xE0, 0x04, 0x05, 0x06, 0x1A, 0xF0]   // control characters
    ] as [[UInt8]])
func aProgramsBytesAreNoText(bytes: [UInt8]) {
    #expect(TextEncoding.read(Data(bytes)) == nil)
}

/// A file whose text wouldn't give the same bytes back opens to read, and says that it wouldn't.
@Test func aFileThatDoesNotComeBackTheSameSaysSo() throws {
    let long = String(repeating: "Договор подписан, сумма указана\n", count: 2_000)
    let samples: [(name: String, data: Data, encoding: TextEncoding, holds: String)] = [
        ("a byte that is no letter", try bytes(long, .windowsCyrillic) + [0x98], .windowsCyrillic, "\u{FFFD}"),
        ("a sign with two codes", try bytes("名前,値段\r\n", .shiftJIS) + [0x87, 0x90], .shiftJIS, "≒"),
        (
            "half a pair in UTF-16", try bytes("Имя, сумма и адрес клиента", .utf16LittleEndian) + [0x3D, 0xD8],
            .utf16LittleEndian, "\u{FFFD}"
        ),
        (
            "a byte left over", try bytes("Имя, сумма и адрес клиента", .utf16LittleEndian) + [0x41],
            .utf16LittleEndian, "клиента\u{FFFD}"
        ),
        // A log cut in the middle of a letter is still UTF-8, not Windows Cyrillic with every letter wrong.
        (
            "UTF-8 cut short", try bytes("Привет, это журнал сервера за вчера", .utf8).dropLast(), .utf8,
            "журнал сервера за вчер\u{FFFD}"
        )
    ]
    for sample in samples {
        let read = try #require(TextEncoding.read(sample.data), "\(sample.name)")
        #expect(read.encoding == sample.encoding && !read.isWhole, "\(sample.name)")
        #expect(read.text.hasSuffix(sample.holds), "\(sample.name): \(read.text.suffix(30))")
    }
}
