import Core
import Foundation

/// Reads what `bsdtar -tvvf` prints of an archive, a line an entry, as `ls -l` has them:
///
///     -rw-r--r--  0 501    20          2 Dec 29 01:16 site/css/a.css
///     lrwxr-xr-x  0 501    20          0 Dec 29 01:16 site/latest -> css/a.css
///     hrw-r--r--  0 501    20          0 Dec 29 01:16 site/same.css link to site/css/a.css
///
/// An owner may have any words in its name, so a line is read from its date, whose months are the C locale's. In a name
/// a line break, a backslash and what doesn't print are escaped as in C, by the byte.
enum ArchiveListing {
    private enum Kind {
        case folder, file
        /// Where a link leads in the archive, or nil when that is outside it.
        case link(String?)
    }

    /// What there is to say of an archive once bsdtar has listed it, or has failed to.
    static func read(_ run: Subprocess.Output) -> FilesArchive.Result {
        let said = String(decoding: run.stderr, as: UTF8.self)
        if said.contains("unable to run program \"zstd") { return .init(entries: [], problem: .needsZstd) }
        // What is no archive is read as mtree, a list of files in words. Such a list may name any file on this Mac, so
        // even a real one isn't an archive here.
        let isWords = run.stdout.suffix(200).firstRange(of: Data("\nArchive Format: mtree".utf8)) != nil
        let isWhole = run.status == 0, list = isWords ? [] : entries(run.stdout)
        if isWords || (list.isEmpty && !isWhole) { return .init(entries: [], problem: .unreadable) }
        return .init(entries: list, problem: run.truncated || run.timedOut ? .tooLong : isWhole ? nil : .damaged)
    }

    /// The entries people put in the archive, without what macOS adds for itself (`__MACOSX`, `._name`) and without
    /// devices and pipes.
    static func entries(_ out: Data) -> [ArchiveEntry] {
        var items: [(path: String, kind: Kind, bytes: Int)] = [], kinds: [String: Kind] = [:]
        // What follows the last line break is a line that was cut.
        for line in out.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).dropLast() {
            // Limit: a path that is in the archive twice (a tar that was added to) is listed and opened as it was
            // first. Unpacking leaves the last, as tar does.
            guard let item = parsed(Array(line)), kinds[item.path] == nil else { continue }
            kinds[item.path] = item.kind
            items.append(item)
        }
        return items.map { item in
            if case .folder = item.kind { return ArchiveEntry(path: item.path + "/") }
            return ArchiveEntry(path: item.path, bytes: item.bytes, source: source(item.path, kinds))
        }
    }

    /// A path's parts, without "." and the empty ones of "//" and of a leading "/". They are split by the byte, as the
    /// disk does it: to a String, "/" with an accent after it is another character.
    static func parts(_ path: String) -> [String] {
        path.utf8.split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }.filter { $0 != "." }
    }

    /// The file whose contents the entry at `path` has: itself, or the one that links lead to. It is spelled as in the
    /// archive, where a link may have an accent as one character and its file as two.
    private static func source(_ path: String, _ kinds: [String: Kind]) -> String? {
        var path = path
        for _ in 0..<8 {   // links may lead round in a circle
            guard let at = kinds.index(forKey: path) else { return nil }
            switch kinds[at].value {
            case .file: return kinds[at].key
            case .link(let next?): path = next
            case .link(nil), .folder: return nil
            }
        }
        return nil
    }

    /// The entry a line is about, or nil for a line that isn't about one, or about one to leave out.
    private static func parsed(_ line: [UInt8]) -> (path: String, kind: Kind, bytes: Int)? {
        guard let mode = line.first, let date = dateRange(in: line) else { return nil }
        var name = line[date.upperBound...], target: [UInt8]?
        let mark = [UInt8(ascii: "l"): " -> ", UInt8(ascii: "h"): " link to "][mode]
        if let mark, let cut = name.firstRange(of: Array(mark.utf8)) {
            target = Array(name[cut.upperBound...])
            name = name[..<cut.lowerBound]
        }
        let path = parts(unescaped(name)), leads = target.map { unescaped($0[...]) }
        guard !path.isEmpty, !path.contains(where: { $0 == "__MACOSX" || $0.hasPrefix("._") }) else { return nil }
        let kind: Kind
        switch mode {
        case UInt8(ascii: "d"): kind = .folder
        case UInt8(ascii: "-"): kind = .file
        case UInt8(ascii: "l"): kind = .link(leads.flatMap { place($0, from: path.dropLast()) })
        case UInt8(ascii: "h"): kind = .link(leads.map { parts($0).joined(separator: "/") })
        default: return nil
        }
        let size = line[..<date.lowerBound].split(separator: UInt8(ascii: " ")).last ?? []
        var bytes = 0
        if case .file = kind { bytes = Int(String(decoding: size, as: UTF8.self)) ?? 0 }
        return (path.joined(separator: "/"), kind, bytes)
    }

    /// Where a symlink in `folder` leads in the archive, or nil when it leads out of it.
    private static func place(_ target: String, from folder: ArraySlice<String>) -> String? {
        guard target.utf8.first != UInt8(ascii: "/") else { return nil }
        var place = folder
        for part in parts(target) {
            guard part == ".." else {
                place.append(part)
                continue
            }
            guard place.popLast() != nil else { return nil }
        }
        return place.joined(separator: "/")
    }

    private static let months: Set<String> = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    /// The date after the size, with the spaces round it: " Dec 29 01:16 ", or " Jan  1  1970 " for another year's.
    private static func dateRange(in line: [UInt8]) -> Range<Int>? {
        let space = UInt8(ascii: " "), digits = UInt8(ascii: "0")...UInt8(ascii: "9")
        // The shortest date is 14 bytes with its spaces.
        for start in line.indices.dropFirst().dropLast(14) where line[start] == space {
            guard digits.contains(line[start - 1]),
                months.contains(String(decoding: line[start + 1..<start + 4], as: UTF8.self)),
                line[start + 4] == space, digits.contains(line[start + 6]), line[start + 7] == space,
                let end = line[(start + 9)...].firstIndex(of: space),
                line[start + 9..<end].allSatisfy({ digits.contains($0) || $0 == UInt8(ascii: ":") })
            else { continue }
            return start..<end + 1
        }
        return nil
    }

    /// What the letters after a backslash stand for: `\n` is a line break.
    private static let letters: [Character: UInt8] = ["a": 7, "b": 8, "t": 9, "n": 10, "v": 11, "f": 12, "r": 13]

    /// The name as it is, from how bsdtar prints it.
    private static func unescaped(_ name: ArraySlice<UInt8>) -> String {
        var out: [UInt8] = [], rest = name
        while let byte = rest.popFirst() {
            guard byte == UInt8(ascii: "\\"), let next = rest.first else {
                out.append(byte)
                continue
            }
            if let octal = UInt8(String(decoding: rest.prefix(3), as: UTF8.self), radix: 8), rest.count >= 3 {
                out.append(octal)
                rest = rest.dropFirst(3)
            } else {
                out.append(letters[Character(UnicodeScalar(next))] ?? next)
                rest = rest.dropFirst()
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
