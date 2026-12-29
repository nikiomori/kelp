import AppKit
import TestSupport
import Testing

@testable import BuiltinBrowser
@testable import Core
@testable import KelpApp
@testable import KelpKit

private typealias Login = BrowserPasswords.Login

private func entry(_ site: String, _ user: String, _ rule: BrowserPasswords.Rule = .ask) throws
    -> BrowserPasswords.Entry
{
    let login = try #require(Login(site: site, username: user))
    return BrowserPasswords.Entry(login: login, made: nil, used: nil, rule: rule)
}

/// The few the user decided on come first, then the long rest, and the search leaves a group out when it has none.
@Test func passwordsAreFoundBySiteAndUsernameUnderWhatAgentsMayDo() throws {
    var list = PasswordList(entries: [
        try entry("bank.example", "sam.k", .hidden), try entry("code.example", "sam"),
        try entry("mail.example", "buyer", .use), try entry("shop.example", "orders")
    ])
    for (needle, found) in [
        ("", ["use mail.example", "hidden bank.example", "ask code.example shop.example"]),
        ("SAM", ["hidden bank.example", "ask code.example"]), (" shop ", ["ask shop.example"]), ("https", [])
    ] {
        list.needle = needle
        let said = list.groups.map { "\($0.rule) " + $0.entries.map(\.login.host).joined(separator: " ") }
        #expect(said == found, "\(needle)")
        #expect(list.shown.map(\.login) == list.groups.flatMap(\.entries).map(\.login))
    }
}

/// A click shows one login, ⌘ adds one or takes it away, ⇧ takes all up to it, and the arrows go on from there.
@Test func severalLoginsAreChosenAtOnce() throws {
    let names = ["a", "b", "c", "d"]
    var list = PasswordList(entries: try names.map { try entry("\($0).example", "sam") })
    let logins = list.entries.map(\.login)
    func on() -> String { list.current.map { String($0.login.host.prefix(1)) }.joined() }
    #expect(on() == "a")
    for (at, keys, chosen) in [
        (1, [], "b"), (3, .shift, "bcd"), (0, .shift, "ab"), (2, .command, "abc"), (1, .command, "ac"),
        (2, [], "c"), (2, .command, "a")   // none left: the first is on show
    ] as [(Int, NSEvent.ModifierFlags, String)] {
        list.pick(logins[at], keys)
        #expect(on() == chosen, "\(names[at]) \(keys.rawValue)")
    }
    for (step, chosen) in [(1, "b"), (1, "c"), (1, "d"), (1, "d"), (-1, "c")] {
        list.move(by: step)
        #expect(on() == chosen)
    }
    list.needle = "nothing"
    list.move(by: 1)
    #expect(list.current.isEmpty)
    list.needle = "b."   // the chosen one isn't listed
    #expect(on() == "b")
}

/// What the sheet says before anything is saved: the new ones, those Kelp has already, what stays behind.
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
    #expect(found.rule == .ask && found.file.hasFolders)
    #expect(found.staying?.components(separatedBy: ", ").count == 4)   // http, the code, the note, the folders
    #expect(try await vault.entries().count == 1)   // reading saved nothing
    try "name,url,username,password\na,https://a.example,ada,p\n".write(to: file, atomically: true, encoding: .utf8)
    let plain = try await PasswordImport.read(file, for: store)
    #expect(plain.staying == nil && !plain.file.hasFolders)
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
