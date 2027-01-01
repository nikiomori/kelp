import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

private func file(_ path: String, _ bytes: Int) -> ArchiveEntry {
    ArchiveEntry(path: path, bytes: bytes, source: path)
}

/// Lines as bsdtar printed them for archives with odd names, owners and dates. A line about nothing to read or unpack,
/// or about what macOS packs for itself, is no entry.
@Test(
    arguments: [
        ("drwxr-xr-x  0 501    0           0 Dec 29 01:16 site/", ArchiveEntry(path: "site/")),
        ("-rw-r--r--  0 501    0           2 Dec  9 01:16 site/css/a.css", file("site/css/a.css", 2)),
        (#"-rw-r--r--  0 501    0           2 Dec 29 01:16 site/back\\slash.txt"#, file(#"site/back\slash.txt"#, 2)),
        (
            #"-rw-r--r--  0 501    0           1 Dec 29 01:16 имя файла/две\nвторая.txt"#,
            file("имя файла/две\nвторая.txt", 1)
        ),
        ("-rw-r--r--  0 Domain Users a 5 b       3 Dec 29 01:21 plain.txt", file("plain.txt", 3)),
        ("-rw-r--r--  0 u            g           3 Jan  1  1970 old.txt", file("old.txt", 3)),
        ("-rw-r--r--  0 u            g           3 Jan  1  10000 future.txt", file("future.txt", 3)),
        ("-rw-r--r--  0 u            g           3 Dec 29 01:21   lead and trail  ", file("  lead and trail  ", 3)),
        ("-rw-r--r--  0 u            g           3 Dec 29 01:21 at Dec 29 01:21 noon", file("at Dec 29 01:21 noon", 3)),
        (
            #"-rw-r--r--  0 0      0           3 Dec 29 01:21 tab\there\001\342\200\256.txt"#,
            file("tab\there\u{1}\u{202E}.txt", 3)
        ),
        (#"-rw-------  0 0      0           5 Dec 29 01:20 \217.txt"#, file("\u{FFFD}.txt", 5)),
        ("-rw-r--r--  0 u      g           2 Dec 29 01:19 ./-dash", file("-dash", 2)),
        ("-rw-r--r--  0 u      g           2 Dec 29 01:19 /abs//x", file("abs/x", 2)),
        ("-rw-r--r--  0 u      g           3 Dec 29 01:19 a b  -> c", file("a b  -> c", 3)),
        ("-rw-r--r--  0 u      g           3 Dec 29 01:19 ../evil.txt", file("../evil.txt", 3)),
        ("drwxr-xr-x  0 u      g           0 Dec 29 01:19 ./", nil),
        ("crw-r--r--  0 0      0         1,3 Dec 29 01:21 dev", nil),
        ("prw-r--r--  0 0      0           0 Dec 29 01:21 fifo", nil),
        ("-rw-r--r--  0 501    0         189 Dec 29 01:21 top/._f.txt", nil),
        ("-rw-r--r--  0 501    0         189 Dec 29 01:21 __MACOSX/top/f.txt", nil),
        ("Archive Format: ZIP 2.0 (deflation),  Compression: none", nil),
        ("", nil)
    ] as [(String, ArchiveEntry?)])
func aLineOfAListingIsAnEntry(line: String, entry: ArchiveEntry?) {
    #expect(ArchiveListing.entries(Data((line + "\n").utf8)) == (entry.map { [$0] } ?? []), "\(line)")
}

/// A link has the contents of the file it leads to in the archive, through other links too. One that leads out of the
/// archive, to a folder or round in a circle has none.
@Test func aLinkInAnArchiveOpensWhatItLeadsTo() {
    let lines = [
        "-rw-r--r--  0 u g  5 Dec 29 01:16 ./site/v2/a.css", "drwxr-xr-x  0 u g  0 Dec 29 01:16 ./site/v2/",
        "lrwxr-xr-x  0 u g  0 Dec 29 01:16 site/latest.css -> v2/a.css",
        "lrwxr-xr-x  0 u g  0 Dec 29 01:16 site/v2/again.css -> .././latest.css",
        "hrw-r--r--  0 u g  0 Dec 29 01:16 same.css link to ./site/v2/a.css",
        "lrwxr-xr-x  0 u g  0 Dec 29 01:16 hosts -> /etc/hosts",
        "lrwxr-xr-x  0 u g  0 Dec 29 01:16 up -> ../site/v2/a.css",
        "lrwxr-xr-x  0 u g  0 Dec 29 01:16 folder -> site/v2",
        "lrwxr-xr-x  0 u g  0 Dec 29 01:16 one -> two", "lrwxr-xr-x  0 u g  0 Dec 29 01:16 two -> one"
    ]
    let entries = ArchiveListing.entries(Data((lines.joined(separator: "\n") + "\n").utf8))
    #expect(entries.count == lines.count)
    let opens = entries.filter { $0.source == "site/v2/a.css" }.map(\.path)
    #expect(opens == ["site/v2/a.css", "site/latest.css", "site/v2/again.css", "same.css"])
    #expect(entries.filter { !opens.contains($0.path) }.allSatisfy { $0.source == nil })
    #expect(entries.reduce(0) { $0 + $1.bytes } == 5)   // a link adds nothing
}

/// A link's file is named as the archive has it, though the link spells its accent the other way: bsdtar finds the file
/// by its bytes.
@Test func aLinkFindsAFileSpelledAnotherWay() throws {
    let lines = [
        "-rw-r--r--  0 u g  5 Dec 29 01:16 \u{438}\u{306}.txt", "lrwxr-xr-x  0 u g  0 Dec 29 01:16 to -> \u{439}.txt"
    ]
    let entries = ArchiveListing.entries(Data((lines.joined(separator: "\n") + "\n").utf8))
    let source = try #require(entries.last?.source)
    #expect(Array(source.unicodeScalars) == Array("\u{438}\u{306}.txt".unicodeScalars))
}

/// A path that is there twice is listed once, and a line cut off at the end isn't taken for a whole one.
@Test func anEntryIsListedOnceAndWhole() {
    let line = "-rw-r--r--  0 u g  5 Dec 29 01:16 a.txt"
    let out = "\(line)\n\(line.replacing(" 5 ", with: " 7 "))\n\(line.replacing("a.txt", with: "b.t"))"
    #expect(ArchiveListing.entries(Data(out.utf8)) == [file("a.txt", 5)])
}

/// Paths are split where the disk splits them. An accent after "/" makes one character of the two, which hid a "..".
@Test func aPathIsSplitByTheByte() {
    #expect(ArchiveListing.parts("a/../\u{301}b//./c/") == ["a", "..", "\u{301}b", "c"])
}

/// The pattern stands for the one name: globs in it are plain characters, it ends where the name does, and what isn't
/// a plain letter goes by its bytes.
@Test(arguments: [
    ("a/b_1.txt", #"a/b_1.txt\044"#), ("a*[b]?", #"a\134\052\134\133b\134\135\134\077\044"#),
    (#"$\^"#, #"\134\044\134\134\134\136\044"#), ("-x %s", #"\055x\040\045s\044"#), ("й\n", #"\320\271\012\044"#),
    ("\u{FFFD}.txt", #"*.txt\044"#)
])
func aNameIsAPatternForItselfOnly(name: String, pattern: String) {
    #expect(ArchiveFiles.pattern(name) == pattern)
}
