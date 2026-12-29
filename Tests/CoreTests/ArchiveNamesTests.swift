import Core
import Foundation
import Testing

/// Which files open as archives, by their names, and what the folder they unpack to is called.
@Test(
    arguments: [
        ("site.zip", "site"), ("/a/Site Export.ZIP", "Site Export"), ("app.jar", "app"), ("a.7z", "a"), ("a.tar", "a"),
        ("site.tar.gz", "site"), ("a.tgz", "a"), ("a.tar.bz2", "a"), ("a.tbz", "a"), ("a.tar.xz", "a"), ("a.txz", "a"),
        ("app-1.2.tar.zst", "app-1.2"), ("a.tzst", "a"), (".zip", nil), ("log.gz", nil), ("Kelp.dmg", nil),
        ("zip", nil),
        ("a.zip/b.txt", nil)
    ] as [(String, String?)])
func anArchiveIsKnownByItsName(path: String, stem: String?) {
    #expect(ArchiveName.stem(path) == stem, "\(path)")
}

/// The copy of an archive's file says which archive it is from, however macOS spells the temporary folder. Nothing
/// else is taken for one.
@Test func aCopyNamesTheArchiveItIsFrom() throws {
    let folder = ArchiveCopies.folder.path, root = folder + "/0123456789abcdef"
    let real = folder.hasPrefix("/private/") ? String(folder.dropFirst("/private".count)) : "/private" + folder
    for (path, start) in [
        (root + "/site.zip/css/a.css", root), (root + "/site.zip/a.css", root),
        (real + "/0123456789abcdef/site.zip/css/a.css", real + "/0123456789abcdef")
    ] {
        let origin = try #require(ArchiveCopies.origin(path), "\(path)")
        #expect(origin.archive == "site.zip" && origin.root == start, "\(path)")
    }
    for path in [root + "/site.zip", root, "/Users/me/kelp-archives/x/site.zip/a.css", "/a/site.zip/a.css"] {
        #expect(ArchiveCopies.origin(path) == nil, "\(path)")
    }
}
