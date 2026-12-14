import Foundation
import TestSupport
import Testing

@testable import Core

private func file(_ text: String) throws -> PasswordFile { try PasswordFile(Data(text.utf8)) }
private func said(_ file: PasswordFile) -> [String] {
    file.rows.map { ([$0.login.origin, $0.login.username, $0.password] + $0.tags).joined(separator: " ") }
}

private let exports: [(String, [String])] = [
    (
        "folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\r\n"
            + "Work,,login,Shop,,,0,https://shop.example/sign-in,ada,p1,\r\n",
        ["https://shop.example ada p1 Work"]
    ),
    (
        "\u{FEFF}Title,Url,Username,Password,OTPAuth,Favorite,Archived,Tags,Notes\n"
            + "Shop,https://shop.example,ada,\"p,\"\"1\",,false,false,Work;Clients,\n",
        ["https://shop.example ada p,\"1 Work Clients"]
    ),
    (
        "Title,Website,Username,Password,One-time password,Favorite status,Archived status,Tags,Notes\n"
            + "Shop,shop.example,ada,p1,,,,,\n", ["https://shop.example ada p1"]
    ),
    ("name,url,username,password,note\nShop,https://shop.example/,ada,p1,\n", ["https://shop.example ada p1"]),
    (
        "Title,URL,Username,Password,Notes,OTPAuth\nshop (ada),https://shop.example/,ada,\" p1 \",,\n",
        ["https://shop.example ada  p1 "]
    ),
    (
        "\"url\",\"username\",\"password\",\"httpRealm\",\"formActionOrigin\",\"guid\"\n"
            + "\"https://shop.example\",\"ada\",\"p1\",,\"\",\"{1}\"\n", ["https://shop.example ada p1"]
    )
]

/// Each manager's own columns, in its own order; Excel's BOM and line ends do no harm.
@Test(arguments: exports)
func aManagersFileIsReadByItsColumns(text: String, rows: [String]) throws {
    #expect(try said(file(text)) == rows)
}

@Test func bitwardensJSONIsReadWithItsFolders() throws {
    let json = """
        {"encrypted": false, "folders": [{"id": "f1", "name": "Work"}], "items": [
          {"type": 1, "folderId": "f1", "name": "Shop", "notes": null, "login": {"username": "ada", "password": "p1",
            "totp": "JBSW", "uris": [{"uri": "https://shop.example/a"}, {"uri": "https://shop.example/b"},
            {"uri": "https://pay.example"}, {"uri": "androidapp://com.shop"}]}},
          {"type": 2, "folderId": null, "name": "Door", "notes": "code"},
          {"type": 1, "folderId": null, "name": "Passkey", "login": {"username": "ada", "password": null, "uris": null}}
        ]}
        """
    let read = try file(json)
    #expect(said(read) == ["https://shop.example ada p1 Work", "https://pay.example ada p1 Work"])
    #expect(read.codes == 1 && read.notes == 1 && read.others == 2 && read.withoutHTTPS == 0)
}

/// What stays behind is counted, so the file isn't deleted as if everything had come over.
@Test func whatIsntTakenIsCounted() throws {
    let read = try file(
        """
        name,url,username,password,note
        Router,http://192.168.1.1/,admin,x,
        App,android://abc==@com.shop/,ada,x,
        Nobody,https://shop.example,,x,
        Passkey,https://shop.example,ada,,
        Shop,https://shop.example,ada,first,a note
        Shop,https://shop.example/again,ada,first,
        Shop,https://shop.example,ada,second,
        """)
    #expect(said(read) == ["https://shop.example ada first"])
    #expect(read.withoutHTTPS == 2 && read.withoutName == 1 && read.others == 1 && read.repeated == 1)
    #expect(read.notes == 1 && read.codes == 0)
}

@Test(arguments: [
    (#"{"encrypted": true, "passwordProtected": true, "data": "2.x"}"#, PasswordFile.Unreadable.encrypted),
    (#"{"name": "kelp"}"#, .unknown), ("{", .unknown), ("", .unknown), ("city,sum\nMoscow,3\n", .unknown)
])
func aFileWithoutPasswordsSaysSo(text: String, error: PasswordFile.Unreadable) {
    #expect(throws: error) { try file(text) }
}

/// What Kelp writes, Kelp reads: every password as it was, with its tags, whatever characters it has.
@Test func exportedPasswordsComeBackTheSame() async throws {
    _ = TestIsolation.root
    let vault = BrowserPasswords(store: UUID())
    let rows = try [
        ("shop.example", "ada", "p,\"1\";\n x ", ["Work", "Clients"]), ("shop.example", "ben", "=пароль", []),
        ("pay.example:8443", "ada, b", "p3", ["Private"])
    ].map { site, user, password, tags in
        (try #require(BrowserPasswords.Login(site: site, username: user)), password, tags)
    }
    for (login, password, tags) in rows {
        try await vault.save(password, for: login)
        try await vault.setTags(tags, for: login)
    }
    let read = try file(await vault.exported())
    try await vault.removeAll()
    #expect(read.rows.map(\.login) == rows.map(\.0))
    #expect(read.rows.map(\.password) == rows.map(\.1) && read.rows.map(\.tags) == rows.map(\.2))
    #expect(read.withoutHTTPS + read.withoutName + read.others + read.repeated == 0)
}

/// Agents know of nothing that was brought in, even when the user had let them know of Private since.
@Test func broughtInPasswordsArePrivateAndReplaceNothing() async throws {
    _ = TestIsolation.root
    let vault = BrowserPasswords(store: UUID())
    let ada = try #require(BrowserPasswords.Login(site: "shop.example", username: "ada"))
    let rows = try file(
        """
        folder,type,login_uri,login_username,login_password
        Clients,login,https://shop.example,ada,theirs
        Clients,login,https://shop.example,ben,p2
        Work,login,https://pay.example,ada,p3
        Private,login,https://bank.example,ada,p4
        """
    ).rows
    do {
        try await vault.save("mine", for: ada)
        try await vault.set(.use, for: BrowserPasswords.Tag.hidden)
        let found = try await vault.unsaved(rows)
        #expect(found.new.count == 3 && found.differing == 1)
        #expect(try await vault.add(rows) == 3)
        #expect(try await vault.add(rows) == 0)
        #expect(try await vault.password(for: ada) == "mine")
        let new = try await vault.entries().filter { $0.login != ada }
        #expect(new.map(\.tags) == [["Private"], ["Work", "Private"], ["Clients", "Private"]])
        #expect(new.allSatisfy { $0.ruling == .hidden })
        #expect(try await vault.rules().tags.first { $0.name == "Clients" }?.rule == .ask)
    } catch {
        try? await vault.removeAll()
        throw error
    }
    try await vault.removeAll()
}
