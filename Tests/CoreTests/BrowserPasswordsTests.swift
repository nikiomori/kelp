import Core
import Foundation
import TestSupport
import Testing

@Test func browserPasswordsMatchOnlyTheExactHTTPSOrigin() throws {
    typealias Login = BrowserPasswords.Login
    let login = try #require(Login(site: " Example.COM:443/sign-in?next=/a#b ", username: " ada "))
    #expect(login.origin == "https://example.com" && login.username == "ada")
    #expect(Login(site: "https://EXAMPLE.com/other", username: "ada") == login)
    #expect(Login(site: "https://sub.example.com", username: "ada") != login)
    #expect(Login(site: "example.com:8443", username: "ada")?.origin == "https://example.com:8443")
    #expect(Login(site: "https://[::1]:8443/page", username: "ada")?.origin == "https://[::1]:8443")
    for site in [
        "", "http://example.com", "file:///tmp/login", "https://", "https://user@example.com",
        "https://a:b@example.com", "example.com:65536", "a b", "example.com\\elsewhere"
    ] {
        #expect(Login(site: site, username: "ada") == nil, "Rejected address: \(site)")
    }
    #expect(Login(site: "example.com", username: " \n") == nil)
}

/// Two fresh handles to the same Keychain service behave like two launches. Another profile and the shared browser
/// are separate even for identical origins and usernames; replacing one password never loses the other accounts.
@Test func browserPasswordsPersistUpdateAndForgetOnlyTheChosenLogin() async throws {
    _ = TestIsolation.root
    let id = UUID(), vault = BrowserPasswords(store: id), reopened = BrowserPasswords(store: id)
    let other = BrowserPasswords(store: UUID()), shared = BrowserPasswords(store: nil)
    let site = "\(UUID().uuidString.lowercased()).example.test"
    let ada = try #require(BrowserPasswords.Login(site: site, username: "ada"))
    let ben = try #require(BrowserPasswords.Login(site: site, username: "ben"))
    let port = try #require(BrowserPasswords.Login(site: site + ":8443", username: "ada"))
    do {
        try await vault.save("old", for: ada)
        try await vault.save("second account", for: ben)
        try await vault.save("other port", for: port)
        try await other.save("other profile", for: ada)
        try await reopened.save("  a '\"\\\nпароль  ", for: ada)
        #expect(try await reopened.logins() == [ada, ben, port])
        #expect(try await vault.logins(for: ada.origin) == [ada, ben])
        #expect(try await vault.password(for: ada) == "  a '\"\\\nпароль  ")
        #expect(try await shared.logins(for: ada.origin).isEmpty)
        await #expect(throws: NSError.self) { try await vault.save("", for: ada) }
        try await vault.remove(ada)
        #expect(try await reopened.logins(for: ada.origin) == [ben])
        await #expect(throws: NSError.self) { try await reopened.password(for: ada) }
        #expect(try await reopened.password(for: ben) == "second account")
        try await vault.removeAll()
        #expect(try await reopened.logins().isEmpty)
        #expect(try await other.password(for: ada) == "other profile")
    } catch {
        try await vault.removeAll()
        try await other.removeAll()
        throw error
    }
    try await other.removeAll()
}
