import AppKit
import Core
import DesignKit
import TestSupport
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// What another profile's agents have for you while the sidebar lists yours: the mark on its icon at the list's foot, the
// card under the pointer, and its icon or name where one of its chats is named (a count, a banner).

private let work = Profile(id: "work", name: "Work", color: "blue")

/// Atlas is Personal's project, Billing is Work's with a group of its own, and Chats is every profile's.
@MainActor private func scene(
    _ sessions: [Session], profiles: [Profile] = [work]
) throws -> (vc: SidebarController, window: NSWindow) {
    let atlas = Repo(id: "r1", name: "Atlas", path: "/tmp/kelp-news-atlas")
    let billing = Repo(id: "r2", name: "Billing", path: "/tmp/kelp-news-billing")
    var archived = Worktree(id: "old", repoId: "r2", branch: "old", path: "/tmp/kelp-news-billing/old")
    archived.archived = true
    let (vc, _, window) = try makeSidebar(
        repos: [atlas, billing, Repo(id: "np", name: "No Project", path: NoProject.path)],
        worktrees: [
            Worktree(id: "w1", repoId: "r1", branch: "main", path: atlas.path),
            Worktree(id: "w2", repoId: "r2", branch: "main", path: billing.path),
            Worktree(id: "fix", repoId: "r2", branch: "fix", path: "\(billing.path)/fix", note: "Fix login"), archived,
            Worktree(id: "wn", repoId: "np", branch: "", path: NoProject.path)
        ], sessions: sessions,
        settings: [SettingKeys.kelpProfiles.key: .array(try profiles.map { try JSONValue.from($0) })])
    vc.app.arrangement.projectProfiles = ["r2": work.id]
    return (vc, window)
}

/// A chat that got into its state `ago` seconds ago: `unread` when nobody looked at it since.
private func chat(
    _ id: String, _ status: AgentStatus, in worktree: String = "w2", unread: Bool = true, ago: TimeInterval = 60,
    parent: String? = nil, profile: String? = nil, summary: String = ""
) -> Session {
    var s = Session(
        id: id, worktreeId: worktree, cwd: "/", command: "claude", agent: "claude", status: status, title: id)
    s.unread = unread
    s.statusAt = Date(timeIntervalSinceNow: -ago)
    s.parent = parent
    s.kelpProfile = profile
    s.summary = summary
    return s
}

extension OneAtATime {
    /// Work's icon says the most urgent thing its chats have for you, and nothing for chats that only work, were
    /// looked at, or aren't Work's to tell.
    @Test func aProfileTellsItsMostUrgentNews() async throws {
        let rows: [(String, [Session], status: AgentStatus?, waiting: [String], working: [String])] = [
            ("nothing there", [], nil, [], []),
            ("finished", [chat("a", .done)], .done, ["a"], []),
            ("finished and looked at", [chat("a", .done, unread: false)], nil, [], []),
            ("only working", [chat("a", .working, ago: 60), chat("b", .working, ago: 900)], nil, [], ["b", "a"]),
            (
                "asks before all", [chat("a", .done), chat("b", .error), chat("c", .waiting, ago: 5)], .waiting,
                ["b", "c", "a"], []
            ),
            ("failed before finished", [chat("a", .done), chat("b", .error)], .error, ["b", "a"], []),
            ("the profile on show", [chat("a", .done, in: "w1")], nil, [], []),
            ("outside every project", [chat("a", .done, in: "wn", profile: "work")], nil, [], []),
            ("in an archived group", [chat("a", .done, in: "old"), chat("b", .working, in: "old")], nil, [], []),
            ("a subagent's result", [chat("a", .done, parent: "p")], nil, [], [])
        ]
        for (name, sessions, status, waiting, working) in rows {
            let (vc, window) = try scene(sessions)
            defer { withExtendedLifetime(window) {} }
            let all = ProfileNews.all(vc.app), news = all["work"]
            #expect(news?.mark.status == status, "\(name)")
            #expect(news?.waiting.map(\.id) ?? [] == waiting, "\(name)")
            #expect(news?.working.map(\.id) ?? [] == working, "\(name)")
            #expect((news == nil) == (waiting + working).isEmpty, "\(name)")
            #expect(all[Profile.defaultId] == nil, "\(name)")
        }
    }

    /// The mark on the icon: in full ink with the chat's own mark, read by VoiceOver, clicked as the icon is. It goes
    /// while its profile is on show, comes back with another, and goes for good once the chat was looked at.
    @Test func theIconCarriesTheMarkUntilTheChatIsLookedAt() async throws {
        let (vc, window) = try scene([chat("a", .done)])
        defer { withExtendedLifetime(window) {} }
        let app = vc.app, row = vc.profileRow
        func work() -> (mark: StatusMark, icon: IconButton) { (row.marks[1], row.avatars[1]) }
        func marked() -> Bool { !work().mark.isHidden }
        await mainActorTurns()
        #expect(row.marks[0].isHidden && marked() && work().mark.status == .done)
        #expect(work().icon.tints?.rest == .labelColor)
        #expect(work().icon.accessibilityLabel() == "Work, Done")
        #expect(work().icon.toolTip == nil)   // its card says more
        vc.view.layoutSubtreeIfNeeded()
        let place = row.convert(work().mark.bounds, from: work().mark)
        #expect(row.convert(work().icon.bounds, from: work().icon).contains(place))
        let middle = row.convert(NSPoint(x: place.midX, y: place.midY), to: row.superview)
        #expect(row.hitTest(middle) === work().icon)

        app.arrangement.showProfile("work")
        await mainActorTurns()
        #expect(!marked() && work().icon.accessibilityLabel() == "Work")
        app.arrangement.showProfile(Profile.defaultId)
        await mainActorTurns()
        #expect(marked())   // switching isn't looking
        app.sessions = [chat("a", .done, unread: false)]
        await mainActorTurns()
        #expect(!marked() && work().icon.tints?.rest == .secondaryLabelColor && work().icon.toolTip == "Work")
    }

    /// The card lists who waits for you, then who works, each with its project and what it says; a row opens its chat,
    /// whose profile the sidebar then lists. A profile with nothing going on has no card.
    @Test func aProfilesCardListsItsChatsAndOpensThem() async throws {
        let (vc, window) = try scene([
            chat("Move the API", .working, ago: 900),
            chat("Fix totals", .done, in: "fix", summary: "Fixed the rounding"),
            chat("Ship it", .waiting, summary: "may I push?")
        ])
        defer { withExtendedLifetime(window) {} }
        let app = vc.app, card = vc.profileRow.card, view = try #require(card.view("work"))
        #expect(view.heading == "Work" && view.profile == work)
        #expect(view.rows.map(\.title) == ["Ship it", "Fix totals", "Move the API"])
        #expect(
            view.rows.map(\.line) == [
                "Billing · Asks: may I push?", "Billing · Fixed the rounding", "Billing · Working"
            ])
        #expect(view.rows.allSatisfy { $0.profile == nil })   // the heading says it
        #expect(card.view(Profile.defaultId) == nil)
        view.open("Fix totals")
        #expect(app.arrangement.shownProfile == "work")
        #expect(app.workbench.workspaceId == "fix")   // that chat's group, not the others'
        #expect(card.view("work") == nil)   // on show now: its chats are in the list
    }

    /// As a chat finishes, the count names it after its profile's icon, unless the sidebar lists that profile.
    @Test(arguments: [false, true]) func theCountNamesTheProfileOfAChatThatFinished(onShow: Bool) async throws {
        let (vc, window) = try scene([chat("a", .working)])
        defer { withExtendedLifetime(window) {} }
        if onShow { vc.app.arrangement.showProfile("work") }
        await mainActorTurns()
        vc.app.sessions = [chat("a", .done, ago: 0)]
        await mainActorTurns()
        func segments(_ view: NSView) -> [SummarySegment] {
            (view as? SummarySegment).map { [$0] } ?? view.subviews.flatMap(segments)
        }
        let named = try #require(segments(vc.view).first { $0.peek != nil })
        #expect(named.peek == .init(name: "a", verb: "done", profile: onShow ? nil : work))
        #expect(named.profileMark.isHidden == onShow)
        let said = try #require(named.accessibilityLabel())
        #expect(said.hasPrefix(onShow ? "a done." : "Work, a done."))
    }

    /// A banner names the profile first; with one profile there's none to name. In a count's card a chat has the icon
    /// of its profile when that isn't the one on show.
    @Test func whereAChatIsNamesItsProfile() throws {
        let rows: [(Session, place: String, alone: String, other: Bool)] = [
            (chat("a", .done), "Work · Billing", "Billing", true),
            (chat("a", .done, in: "fix"), "Work · Fix login · Billing", "Fix login · Billing", true),
            (chat("a", .done, in: "w1"), "Personal · Atlas", "Atlas", false),
            (chat("a", .done, in: "wn", profile: "work"), "Work · Chats", "Chats", true)
        ]
        for (session, place, alone, other) in rows {
            let (vc, window) = try scene([session])
            let arrangement = vc.app.arrangement
            #expect(arrangement.place(of: session) == place)
            #expect((arrangement.otherProfile(of: session) == work) == other, "\(place)")
            let (one, second) = try scene([session], profiles: [])
            #expect(one.app.arrangement.place(of: session) == alone)
            #expect(one.app.arrangement.otherProfile(of: session) == nil && ProfileNews.all(one.app).isEmpty)
            withExtendedLifetime((window, second)) {}
        }
    }
}
