import AppKit
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import Core
@testable import CorePasswords
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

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

/// A login goes to another group as the user decides on it. It is lit there while it is on show, and no longer.
@MainActor @Test func aRowThatChangedItsGroupIsLitOnlyWhileItIsOnShow() async throws {
    _ = TestIsolation.root
    let app = AppModel(), store = UUID(), vault = BrowserPasswords(store: store), size = NSSize(width: 700, height: 400)
    let logins = try ["a.example", "b.example", "c.example"].map { try #require(Login(site: $0, username: "sam")) }
    for login in logins { try await vault.save("secret", for: login) }
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let page = NSHostingView(rootView: PasswordsPage(app: app, store: store))
    window.contentView = page
    window.orderFront(nil)
    defer { window.close() }
    /// Where a row's plate is drawn, from the top, by a line of pixels between its edge and its tile.
    func lit() -> [ClosedRange<Int>] {
        guard let rep = page.bitmapImageRepForCachingDisplay(in: page.bounds) else { return [] }
        page.cacheDisplay(in: page.bounds, to: rep)
        let scale = rep.pixelsHigh / Int(size.height), x = Int(Metrics.rowPlateInset + 4) * scale
        let below = Int(TextSize.of(Metrics.rowTwoLine))   // under the search field, which has an edge there
        let on = (below..<Int(size.height)).filter { (rep.colorAt(x: x, y: $0 * scale)?.alphaComponent ?? 0) > 0.02 }
        return IndexSet(on).rangeView.map { $0.lowerBound...($0.upperBound - 1) }
    }
    func click(_ y: Int) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 150, y: Int(size.height) - y), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            event.map(window.sendEvent)
        }
    }
    #expect(try await waitFor { lit().count == 1 })
    let first = try #require(lit().first), row = first.count + Int(Metrics.lineGap), middle = first.lowerBound + row / 2
    click(middle + 2 * row)
    #expect(try await waitFor { lit().first?.contains(middle + 2 * row) == true })
    await app.part { PasswordBook() }.change(store) { try await $0.set(.use, for: [logins[2]]) }
    #expect(try await waitFor { lit().first?.contains(middle) == true })   // the one in the group on top
    let heading = Int(TextSize.of(Metrics.rowSection) + Metrics.gapTight + Metrics.lineGap)
    click(middle + row + heading)
    #expect(try await waitFor { lit().contains { $0.contains(middle + row + heading) } })
    #expect(try await waitFor { lit().count == 1 }, "\(lit())")
    try await vault.removeAll()
}

/// What the sheet says before anything is saved: the new ones, those Kelp has already, what stays behind.
@MainActor @Test func anImportSaysWhatWillComeAndWhatStaysInTheFile() async throws {
    let bitwarden = Bitwarden(AppModel())
    let folder = URL(fileURLWithPath: TestIsolation.root)
    let store = UUID(), vault = BrowserPasswords(store: store)
    let file = folder.appendingPathComponent("import-\(UUID().uuidString).csv")
    try """
    folder,type,name,notes,login_uri,login_username,login_password,login_totp
    Shops,login,a,,https://shop.example,ada,p1,
    Shops,login,b,a note,https://pay.example,ada,p2,JBSW
    Private,login,c,,https://bank.example,ada,p3,
    ,login,f,,https://club.example,ada,same,
    Home,login,d,,http://router.example,admin,p4,
    ,login,e,,https://mail.example,ada,theirs,
    """.write(to: file, atomically: true, encoding: .utf8)
    try await vault.save("mine", for: #require(Login(site: "mail.example", username: "ada")))
    try await vault.save("same", for: #require(Login(site: "club.example", username: "ada")))
    let found = try await PasswordImport.read(file, for: store, beside: bitwarden)
    #expect(found.new.map(\.password) == ["p1", "p2", "p3"] && found.manager == nil)
    #expect(found.had == [.init(place: "Kelp", same: 1, other: 1)] && found.rule == .ask && found.file.hasFolders)
    // http, the code, the note, the folders; and, before the file goes, the one with another password in Kelp
    #expect(found.staying?.components(separatedBy: ", ").count == 4)
    #expect(found.onlyThere?.components(separatedBy: ", ").count == 5)
    #expect(try await vault.entries().count == 2)   // reading saved nothing
    try "name,url,username,password\na,https://a.example,ada,p\n".write(to: file, atomically: true, encoding: .utf8)
    let plain = try await PasswordImport.read(file, for: store, beside: bitwarden)
    #expect(plain.staying == nil && plain.onlyThere == nil && !plain.file.hasFolders)
    try await vault.removeAll()
}

/// Open Google takes the sheet away, as the page is a tab of the same window. It is back, at the same step, once the
/// Passwords tab is; one that was closed isn't.
@MainActor @Test func theSheetGoesOnAfterTheUserWasAtGoogle() async throws {
    _ = TestIsolation.root
    let app = AppModel(), adding = AddingPasswords(), size = NSSize(width: 700, height: 400)
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let page = NSHostingView(rootView: PasswordsPage(app: app, store: UUID(), adding: adding))
    window.orderFront(nil)
    defer { window.close() }
    for (step, returns) in [(AddingPasswords.Step.google, true), (.sources, false)] {
        window.contentView = page
        (adding.step, adding.isOpen) = (step, true)
        #expect(try await waitFor { window.attachedSheet != nil })
        adding.isOpen = false
        #expect(try await waitFor { window.attachedSheet == nil })
        window.contentView = NSView()   // another tab
        await mainActorTurns()
        window.contentView = page
        await mainActorTurns()
        #expect(adding.isOpen == returns)
        adding.isOpen = false
        #expect(try await waitFor { window.attachedSheet == nil })
    }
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
    // Not deferred: those all have the number -1, and what another test's window just had there would count here too.
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false
    )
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
