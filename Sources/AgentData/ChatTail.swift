import Core
import Foundation

/// The end of a conversation file as the chat view reads it: without the pictures' bytes, because one screenshot can
/// take more of the file than an hour of talk.
public enum ChatTail {
    /// The most of a file read for one look at it.
    public static let most = 64 << 20
    /// A shorter value is left as it is: it may be no picture, and it costs nothing.
    static let shortest = 1024

    /// Returns the last whole lines of `url` that hold `count` bytes besides pictures, and whether the file has more
    /// before them. nil when there is no such file.
    public static func read(_ url: URL, count: Int, most: Int = most) -> (data: Data, cut: Bool)? {
        var back = count
        while true {
            guard let (slim, whole) = ChatLines.read(url, count: back, slim: true) else { return nil }
            if whole || back >= most || slim.count >= count / 2 { return (slim, !whole) }
            back = min(back * 4, most)
        }
    }

    /// Empties each picture's base64 in the file's JSON. Its block stays, so a reader still knows a picture was there.
    /// The same words inside a string have their quotes escaped, so they never match.
    static func withoutPictures(_ data: Data) -> Data {
        data.withUnsafeBytes { bytes in
            let quote = UInt8(ascii: "\"")
            var out = Data(), from = 0, at = 0   // `at` is right after a quote
            while bytes.count - at > shortest {
                // Everything but a picture has a quote every few words, so most of a file is stepped over.
                var near = at + shortest - 1
                while near >= at, bytes[near] != quote { near -= 1 }
                guard near < at else {
                    at = near + 1
                    continue
                }
                let rest = UnsafeRawBufferPointer(rebasing: bytes[at...])
                let end =
                    rest.baseAddress.flatMap { memchr($0, 34, rest.count) }
                    .map { bytes.baseAddress?.distance(to: $0) ?? 0 } ?? bytes.count
                if let start = picture(in: bytes, at: at) {
                    out.append(contentsOf: bytes[from..<start])
                    from = end
                }
                at = min(end + 1, bytes.count)
            }
            guard from > 0 else { return data }
            out.append(contentsOf: bytes[from...])
            return out
        }
    }

    /// Where the picture's bytes begin when the value at `at` is one.
    private static func picture(in bytes: UnsafeRawBufferPointer, at: Int) -> Int? {
        func follows(_ key: StaticString) -> Bool {
            at >= key.utf8CodeUnitCount
                && bytes[(at - key.utf8CodeUnitCount)..<at].elementsEqual(key.withUTF8Buffer { Array($0) })
        }
        if follows(#""data":""#) || follows(#""base64":""#) || follows(#""Data":""#) { return at }
        let isLink = follows(#""uri":""#) || follows(#""url": ""#)
        return isLink && bytes[at...].starts(with: Data("data:".utf8)) ? at + 5 : nil
    }
}
