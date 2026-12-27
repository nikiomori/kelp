import AppKit
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import Core
@testable import KelpApp
@testable import KelpKit

private typealias Login = BrowserPasswords.Login

private func entry(_ site: String, _ user: String, _ tags: [String] = []) throws -> BrowserPasswords.Entry {
    let login = try #require(Login(site: site, username: user))
    return BrowserPasswords.Entry(login: login, tags: tags, made: nil, used: nil, rule: .ask, ruledBy: tags.first)
}

@Test func passwordsAreFoundBySiteUsernameAndTag() throws {
    var list = PasswordList(
        entries: [
            try entry("bank.example", "sam.k", ["Private"]), try entry("code.example", "sam", ["Work"]),
            try entry("shop.example", "orders", ["Work"])
        ], tags: ["Work", "Private"])
    for (needle, tag, found) in [
        ("", nil, ["bank.example", "code.example", "shop.example"]), ("SAM", nil, ["bank.example", "code.example"]),
        (" shop ", nil, ["shop.example"]), ("sam", "Work", ["code.example"]), ("", "Private", ["bank.example"]),
        ("https", nil, [])
    ] as [(String, String?, [String])] {
        (list.needle, list.tag) = (needle, tag)
        #expect(list.shown.map(\.login.host) == found, "\(needle) \(tag ?? "-")")
    }
    (list.needle, list.tag) = ("", nil)
    let logins = list.entries.map(\.login)
    #expect(list.current(nil)?.login == logins[0] && list.current(logins[2])?.login == logins[2])
    #expect(list.next(to: nil, by: 1) == logins[1] && list.next(to: logins[2], by: 1) == logins[2])
    list.needle = "nothing"
    #expect(list.current(logins[0]) == nil && list.next(to: logins[0], by: 1) == nil)
}

/// What the sheet says before anything is saved: the new ones, those Kelp has already, the tags, what stays behind.
@Test func anImportSaysWhatWillComeAndWhatStaysInTheFile() async throws {
    let folder = URL(fileURLWithPath: TestIsolation.root)
    let store = UUID(), vault = BrowserPasswords(store: store)
    let file = folder.appendingPathComponent("import-\(UUID().uuidString).csv")
    try """
    folder,type,name,notes,login_uri,login_username,login_password,login_totp
    Shops,login,a,,https://shop.example,ada,p1,
    Shops,login,b,a note,https://pay.example,ada,p2,JBSW
    Private,login,c,,https://bank.example,ada,p3,
    Home,login,d,,http://router.example,admin,p4,
    ,login,e,,https://mail.example,ada,theirs,
    """.write(to: file, atomically: true, encoding: .utf8)
    try await vault.save("mine", for: #require(Login(site: "mail.example", username: "ada")))
    let found = try await PasswordImport.read(file, for: store)
    #expect(found.new.map(\.password) == ["p1", "p2", "p3"] && found.differing == 1)
    #expect(found.tags == ["Shops"] && found.file.hasFolders)
    #expect(found.staying?.components(separatedBy: ", ").count == 3)   // http, the code, the note
    #expect(try await vault.entries().count == 1)   // reading saved nothing
    try "name,url,username,password\na,https://a.example,ada,p\n".write(to: file, atomically: true, encoding: .utf8)
    let plain = try await PasswordImport.read(file, for: store)
    #expect(plain.staying == nil && plain.tags.isEmpty && !plain.file.hasFolders)
    try await vault.removeAll()
}

@MainActor @Test func aPasswordIsRevealedOnlyToTheMacsOwner() async throws {
    _ = TestIsolation.root
    let store = UUID(), login = try #require(Login(site: "example.test", username: "ada")), book = PasswordBook()
    book.unlock = { _ in false }
    #expect(await book.change(store) { try await $0.save("secret", for: login) } && book.changes == 1)
    #expect(await book.reveal(login, in: store) == nil)
    book.unlock = { _ in true }
    #expect(await book.reveal(login, in: store) == "secret")
    try await BrowserPasswords(store: store).removeAll()
}

/// Nothing is written, nor asked where, before the Mac's owner said it's them; the file is theirs alone to open, also
/// where one that others could read was before.
@MainActor @Test func passwordsAreExportedOnlyByTheMacsOwner() async throws {
    let file = URL(fileURLWithPath: TestIsolation.root).appendingPathComponent("export-\(UUID().uuidString).csv")
    let store = UUID(), login = try #require(Login(site: "example.test", username: "ada")), book = PasswordBook()
    var asked = 0
    book.unlock = { _ in false }
    try await BrowserPasswords(store: store).save("secret", for: login)
    func export() async -> Bool {
        await book.export(store) {
            asked += 1
            return file
        }
    }
    #expect(await !export())
    #expect(asked == 0 && !FileManager.default.fileExists(atPath: file.path))
    #expect(
        FileManager.default.createFile(
            atPath: file.path, contents: Data(repeating: 120, count: 9000), attributes: [.posixPermissions: 0o644]))
    book.unlock = { _ in true }
    #expect(await export())
    #expect(try PasswordFile(Data(contentsOf: file)).rows.map(\.password) == ["secret"])
    #expect(try await String(contentsOf: file, encoding: .utf8) == BrowserPasswords(store: store).exported())
    let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
    #expect(await !book.export(store) { nil })
    try await BrowserPasswords(store: store).removeAll()
}

@MainActor @Test func aCopiedPasswordLeavesTheClipboardUnlessAnotherCopyCame() async throws {
    let board = NSPasteboard(name: .init("kelp-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let leaving = PasswordBook.copySecret("secret", to: board, for: .milliseconds(50))
    #expect(board.string(forType: .string) == "secret")
    #expect(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
    try await leaving.value
    #expect(board.string(forType: .string) == nil)
    let next = PasswordBook.copySecret("secret", to: board, for: .milliseconds(50))
    board.clearContents()
    board.setString("mine", forType: .string)
    try await next.value
    #expect(board.string(forType: .string) == "mine")
}

/// An agent may ask for the window's picture. The Passwords tab is painted over in it, also just after it went.
@MainActor @Test func thePasswordsTabIsPaintedOverInTheWindowsPicture() throws {
    let tab = passwordsTab(uri: "passwords:", workspace: nil, app: AppModel())
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    window.contentView = content
    #expect(PrivateView.places(in: window).isEmpty)
    tab.view.frame = NSRect(x: 100, y: 0, width: 300, height: 200)
    content.addSubview(tab.view)
    tab.view.layoutSubtreeIfNeeded()
    #expect(PrivateView.places(in: window) == [tab.view.frame])
    tab.view.removeFromSuperview()
    #expect(PrivateView.places(in: window) == [tab.view.frame])
}

/// Nor are the user's web pages and the list of them in it. The chats beside them are.
extension OneAtATime {
    @MainActor @Suite(.serialized) struct PagesInThePicture {
        @Test func theUsersPagesArePaintedOver() async throws {
            let rig = try HalvesRig()
            defer {
                rig.see(.chats)
                rig.end()
            }
            rig.see(.chats)
            rig.bench.inspectorPanel = "files"
            rig.lay()
            let before = PrivateView.places(in: rig.window)
            #expect(!before.contains { $0.width > 100 })
            rig.see(.both)
            rig.main.showInspector(panel: BrowserPlace.panel)
            let list = try #require((rig.bench.place as? BrowserPlace)?.side)
            #expect(try await waitFor { list.window != nil })
            rig.lay()
            let places = PrivateView.places(in: rig.window)
            for own in [rig.page, list.convert(list.bounds, to: nil)] {
                #expect(own.width > 100 && places.contains { $0.contains(own) })
            }
            #expect(!places.contains { $0.minX < rig.wall - 1 })
        }
    }
}

@MainActor @Test func aCoveredPlaceKeepsNothingOfThePicture() throws {
    let context = try #require(
        CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
    let picture = try #require(context.makeImage()), size = NSSize(width: 20, height: 10)   // 2 pixels a point
    let place = NSRect(x: 10, y: 0, width: 10, height: 5)   // the lower right quarter
    let covered = NSBitmapImageRep(cgImage: try #require(PrivateView.cover([place], in: picture, of: size)))
    func red(_ x: Int, _ y: Int) -> Bool {   // y from the top
        let color = covered.colorAt(x: x, y: y)
        return (color?.redComponent ?? 0) > 0.9 && (color?.greenComponent ?? 1) < 0.3
    }
    #expect(red(5, 15) && red(30, 4) && !red(21, 11) && !red(39, 19))
    #expect(PrivateView.cover([place], in: picture, of: .zero) == nil)
}
