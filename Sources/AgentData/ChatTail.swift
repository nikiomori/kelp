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
            guard let tail = Data(tail: back, of: url) else { return nil }
            let whole = tail.count < back
            let slim = withoutPictures(whole ? tail : afterFirstLine(tail))
            if whole || back >= most || slim.count >= count / 2 { return (slim, !whole) }
            back = min(back * 4, most)
        }
    }

    private static func afterFirstLine(_ data: Data) -> Data {
        data.firstIndex(of: 10).map { data[($0 + 1)...] } ?? Data()
    }

    /// Empties each picture's base64 in the file's JSON. Its block stays, so a reader still knows a picture was there.
    /// The same words inside a string have their quotes escaped, so they never match.
    static func withoutPictures(_ data: Data) -> Data {
        var out = Data(), from = data.startIndex
        let keys = [Data(#""data":""#.utf8), Data(#""base64":""#.utf8)]
        var next = keys.map { data.range(of: $0) }
        while let key = next.compactMap({ $0 }).min(by: { $0.lowerBound < $1.lowerBound }) {
            let end = data[key.upperBound...].firstIndex(of: UInt8(ascii: "\"")) ?? data.endIndex
            if end - key.upperBound >= shortest {
                out += data[from..<key.upperBound]
                from = end
            }
            for other in keys.indices where (next[other]?.lowerBound ?? data.endIndex) < end {
                next[other] = data.range(of: keys[other], in: end..<data.endIndex)
            }
        }
        return from == data.startIndex ? data : out + data[from...]
    }
}
