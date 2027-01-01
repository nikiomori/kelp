import Foundation
import Testing

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser

extension OneAtATime {
    /// A page that isn't open is read as a stranger sees it, with what its script adds, and one that asks to sign in
    /// isn't read at all.
    @MainActor @Test func aPageThatIsntOpenIsReadAsAStranger() async throws {
        let site = try await LoginSite(secure: false)
        defer { site.stop() }
        let home = try #require(URL(string: site.origin + "/home"))
        let said = await PageVisit().read(home)
        #expect(said?.title == "Home" && said?.text == "Hi, stranger")
        let signIn = try #require(URL(string: site.origin + "/login"))
        #expect(await PageVisit().read(signIn) == nil)
        site.stop()
        let gone = try #require(URL(string: "http://localhost:1/"))
        #expect(await PageVisit().read(gone) == nil)
        #expect(await PageVisit().read(URL(fileURLWithPath: "/etc/hosts")) == nil)
    }
}
