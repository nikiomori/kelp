import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import KelpKit

// A profile's browser: with "Own logins and cookies" on, the browser tabs of its projects keep a WebKit store of their
// own, the same one at every launch, which goes with the profile. Usage groups the plans by profile once there are two.

/// An app that knows `profiles` (as settings.json lists them), with project "p" (workspace "w") in profile `bound`.
@MainActor private func app(_ profiles: [Profile], bound: String?) throws -> AppModel {
    _ = testHome
    let app = AppModel(builtins: [Builtins.browser])
    app.settings.apply([SettingKeys.kelpProfiles.key: .array(try profiles.map { try JSONValue.from($0) })])
    app.repos = [Repo(id: "p", name: "Pages", path: "/tmp")]
    app.worktrees = [Worktree(id: "w", repoId: "p", branch: "main", path: "/tmp")]
    app.arrangement.projectProfiles = bound.map { ["p": $0] } ?? [:]
    return app
}

private func profile(_ id: String, separate: Bool?) -> Profile {
    var profile = Profile(id: id, name: id)
    profile.browserSeparate = separate
    return profile
}

/// A browser tab in a project of a profile with its own logins uses the profile's store; with the switch off (or never
/// turned), and in the default profile's projects, the store every profile shares.
@MainActor @Test func aProfilesOwnLoginsAreAStoreOfItsOwn() throws {
    let work = profile("work", separate: true), home = profile("home", separate: true)
    let rows: [(profiles: [Profile], bound: String?, store: UUID?, why: String)] = [
        ([work], work.id, work.browserStore, "switch on"),
        ([work, home], home.id, home.browserStore, "each profile its own"),
        ([profile("work", separate: false)], "work", nil, "switch turned off"),
        ([profile("work", separate: nil)], "work", nil, "switch never turned"),
        ([work], nil, nil, "a project of the default profile"),
        ([profile(Profile.defaultId, separate: true), work], nil, nil, "the default profile always shares")
    ]
    for row in rows {
        let tab = BrowserTab(uri: "about:blank", app: try app(row.profiles, bound: row.bound), workspace: "w")
        let store = tab.web.configuration.websiteDataStore
        #expect(store.identifier == row.store, "\(row.why)")
        #expect(store.isPersistent, "\(row.why)")
    }
    #expect(work.browserStore != home.browserStore)
}

/// The store is named from the profile's id, so the profile read anew from settings.json at the next launch names the
/// same one.
@Test func aProfilesStoreIsTheSameAtEveryLaunch() throws {
    let saved = try JSONValue.from(profile(UUID().uuidString, separate: true))
    #expect(try saved.decode(Profile.self).ownBrowser)
    #expect(try saved.decode(Profile.self).browserStore == saved.decode(Profile.self).browserStore)
    #expect(try saved.decode(Profile.self).browserStore != profile(UUID().uuidString, separate: true).browserStore)
}

extension OneAtATime {
    /// A page opened in a workspace's editor area is built there, with its project's profile's store.
    @Test func aPageOpenedInAProjectKeepsItsProfilesLogins() throws {
        _ = NSApplication.shared
        let work = profile("work", separate: true), app = try app([work], bound: work.id)
        app.extensions.reload()
        let main = MainWindowController(app: app)
        defer { withExtendedLifetime(main) {} }
        app.workbench.show(workspace: "w")
        let page = try #require(app.workbench.openBeside("about:blank#profile", in: "w"))
        let tab = try #require(app.workbench.content(page, in: "w") as? BrowserTab)
        #expect(tab.web.configuration.websiteDataStore.identifier == work.browserStore)
    }

    /// Sign Out clears cookies but not explicitly saved passwords. Deleting the profile forgets both.
    @Test func aProfilesStoreGoesWithItAndWithSignOut() async throws {
        let work = profile(UUID().uuidString, separate: true)
        let passwords = BrowserPasswords(store: work.browserStore)
        let login = try #require(BrowserPasswords.Login(site: "example.com", username: "test"))
        try await passwords.save("test only", for: login)
        let cookie = try #require(
            HTTPCookie(properties: [.domain: "example.com", .path: "/", .name: "signed", .value: "in"]))
        do {   // let go of before it's deleted, as a closed tab lets go of it
            let store = WKWebsiteDataStore(forIdentifier: work.browserStore), cookies = store.httpCookieStore
            await cookies.setCookie(cookie)
            #expect(await cookies.allCookies().count == 1)
            await BrowserSettings.signOutEverywhere()
            #expect(await cookies.allCookies().isEmpty)
            #expect(try await passwords.password(for: login) == "test only")
        }
        #expect(await WKWebsiteDataStore.allDataStoreIdentifiers.contains(work.browserStore))
        try await ProfilesSettings.removeBrowser(work)
        #expect(try await passwords.logins().isEmpty)
        #expect(await !WKWebsiteDataStore.allDataStoreIdentifiers.contains(work.browserStore))
    }
}

/// Usage's plans with two profiles: under each profile, in Settings order, the agents it runs on their own login (the
/// one whose limits are read), so a login two profiles use is under both, and a profile with none isn't listed. With
/// one profile the cards stand together, as before.
@MainActor @Test func usagePlansGroupByProfile() {
    func card(_ id: String) -> PlanCards.Card { (UsageView.Row(id: id, name: id, fullName: id), []) }
    let cards = [card("claude"), card("codex")]
    var work = Profile(id: "work", name: "Work"), other = Profile(id: "other", name: "Other")
    work.accounts = ["claude": "Work account"]
    other.accounts = ["claude": "a", "codex": "b"]
    #expect(PlanCards.byProfile(cards, [.personal]) == nil)
    let groups = PlanCards.byProfile(cards, [.personal, work, other]) ?? []
    #expect(groups.map(\.profile.id) == [Profile.defaultId, "work"])
    #expect(groups.map { $0.cards.map(\.row.id) } == [["claude", "codex"], ["codex"]])
}
