import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// The browser's live folders: a tab for each open pull request, as long as it's open.

private func pull(
    _ number: Int, _ title: String = "", by author: String = "me", review: [String] = [], failed: Int = 0
) -> GitHub.PullRequest {
    var made = GitHub.PullRequest(
        number: number, title: title.isEmpty ? "Pull \(number)" : title, url: "https://github.com/o/r/pull/\(number)",
        author: author, headRefName: "b\(number)", isDraft: false, state: "OPEN", checks: .init(failed: failed))
    made.reviewRequests = review
    return made
}

private typealias Read = LiveFolders.Read

@Test func aLiveFoldersTabsFollowThePullRequests() throws {
    var tabs = PlaceTabs()
    let mine = tabs.open("https://a.example")
    let folder = tabs.makeLive("Atlas", from: .init(project: "r1"))
    #expect(tabs.groups.map(\.id) == [folder])   // empty, it stays
    func titles() -> [String] { tabs.pages.filter { $0.group == folder }.map(\.title) }

    tabs.fill(folder, with: [Read(project: "r1", pulls: [pull(8), pull(5)])], open: [])
    #expect(titles() == ["Pull 8", "Pull 5"] && tabs.front == mine)
    tabs.fill(folder, with: [Read(project: "r1", pulls: [pull(9), pull(8, "Renamed"), pull(5)])], open: [])
    #expect(titles() == ["Pull 9", "Renamed", "Pull 5"])
    let before = tabs
    tabs.fill(folder, with: [Read(project: "r1", pulls: nil)], open: [])   // couldn't be read
    #expect(tabs == before)

    let eight = try #require(tabs.pages.first { $0.title == "Renamed" }?.id)
    tabs.fill(folder, with: [Read(project: "r1", pulls: [])], open: [eight])   // all closed, one is being read
    #expect(titles() == ["Renamed"])
    tabs.fill(folder, with: [Read(project: "r1", pulls: [])], open: [])
    #expect(titles().isEmpty && tabs.closed.isEmpty && tabs.groups.count == 1)
}

@Test func aProjectThatLeftKelpTakesItsPullRequestsAlong() {
    var tabs = PlaceTabs()
    let folder = tabs.makeLive("Mine", from: .init())
    tabs.fill(
        folder, with: [Read(project: "r1", pulls: [pull(1)]), Read(project: "r2", pulls: [pull(1), pull(2)])], open: [])
    #expect(tabs.pages.map(\.project) == ["r1", "r2"])   // the same repository in two projects: one tab each
    tabs.fill(folder, with: [Read(project: "r1", pulls: [pull(1)])], open: [])
    #expect(tabs.pages.map(\.project) == ["r1"])
}

@Test func aPullRequestsTabThatLeavesItsFolderIsATabLikeAnyOther() throws {
    var tabs = PlaceTabs()
    let folder = tabs.makeLive("Atlas", from: .init(project: "r1")), read = [Read(project: "r1", pulls: [pull(3)])]
    tabs.fill(folder, with: read, open: [])
    let id = try #require(tabs.pages.first?.id)
    #expect(tabs[id]?.stays == true)
    tabs.move(id, to: .loose(0))
    #expect(tabs[id]?.stays == false && tabs[id]?.pinnedAt == nil)
    tabs.fill(folder, with: read, open: [])   // the folder has its own again
    #expect(tabs.pages.count == 2 && tabs.pages.filter(\.stays).count == 1)
    let own = try #require(tabs.pages.first(where: \.stays)?.id)
    tabs.pin(own)
    #expect(tabs[own]?.project == nil && tabs[own]?.pinnedAt == pull(3).url)
    tabs.ungroup(folder)
    #expect(tabs.groups.isEmpty)

    var all = PlaceSpaces(tabs)
    all.tabs.fill(all.tabs.makeLive("Atlas", from: .init(project: "r1")), with: read, open: [])
    let home = all.current, moved = try #require(all.tabs.pages.first { $0.project != nil }?.id)
    all.add("Work")
    let work = all.current
    all.current = home
    all.send(moved, to: work)
    #expect(all.spaces[1].tabs[moved]?.stays == false)
}

@Test(arguments: [
    ("https://github.com/o/r/pull/58", true), ("https://github.com/o/r/pull/58/files", true),
    ("https://github.com/o/r/pull/58#issue-1", true), ("https://github.com/o/r/pull/585", false),
    ("https://github.com/o/r", false)
])
func aTabIsOnItsPullRequest(address: String, isOn: Bool) {
    let page = PlaceTabs.Page(
        id: "a", address: "", pinnedAt: "https://github.com/o/r/pull/58", project: "r1")
    #expect(page.isOnPull(at: address) == isOn)
}

@MainActor @Test func mineAreThoseIMadeAndThoseThatWaitForMyReview() {
    #expect(LiveFolders.isFor("me", pull(1)) && LiveFolders.isFor("me", pull(1, by: "ann", review: ["me"])))
    #expect(!LiveFolders.isFor("me", pull(1, by: "ann", review: ["bob"])))
    #expect(LiveFolders.mark(pull(1, review: ["me"], failed: 1), me: "me").color == .textOrange)
    #expect(LiveFolders.mark(pull(1, failed: 1), me: "me").color == .textRed)
    #expect(LiveFolders.mark(pull(1), me: nil).color == .secondaryLabelColor)
}

@MainActor @Test func theBrowsersLiveFolderShowsWhatKelpdReads() async throws {
    _ = testHome
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let main = MainWindowController(app: app)
    defer { main.window?.orderOut(nil) }
    app.repos = [Repo(id: "r1", name: "Atlas", path: "/tmp/atlas")]
    app.worktrees = [Worktree(id: "a", repoId: "r1", branch: "a", path: "/tmp/atlas/a")]
    app.workbench.show(workspace: "a")
    let place = try app.workbench.openBrowser()
    place.restore()
    let start = try #require(place.tabs.front)

    func menu() -> NSMenu? {
        place.side.addMenu().items.first { $0.title == "New Folder of Open Pull Requests" }?.submenu
    }
    let live = try #require(menu())
    live.performActionForItem(at: try #require(live.items.firstIndex { $0.title == "Atlas" }))
    let folder = try #require(place.tabs.groups.first)
    #expect(menu()?.items.last?.isEnabled == false)   // it's there already
    #expect(place.folders.note(folder, count: 0) == nil)   // not known yet
    app.land(PRsEvent(repo: "r1", error: "no network"))
    #expect(place.folders.note(folder, count: 0)?.why == "no network")
    app.land(PRsEvent(repo: "r1", prs: []))
    #expect(place.folders.note(folder, count: 0)?.words == "None open")

    app.land(PRsEvent(repo: "r1", prs: [pull(7, failed: 1)]))
    #expect(try await waitFor { place.tabs.pages.count == 2 })
    let page = try #require(place.tabs.pages.first { $0.project == "r1" })
    #expect(place.live[page.id] == nil && place.tabs.front == start)   // nothing loads by itself
    #expect(try await waitFor { place.side.row(page.id)?.toolTip?.contains("Checks failed") == true })

    place.tabs.front = page.id
    let tab = try #require(place.live[page.id])
    tab.web.loadHTMLString("<title>Pull 7 by me · GitHub</title>", baseURL: URL(string: page.address))
    #expect(try await waitFor(40) { tab.page.title == "Pull 7 by me · GitHub" })
    #expect(place.tabs[page.id]?.title == "Pull 7")
    app.land(PRsEvent(repo: "r1", prs: [pull(9)]))   // merged while its page is in front, as another came
    #expect(try await waitFor { place.tabs.pages.contains { $0.title == "Pull 9" } })
    #expect(place.tabs[page.id] != nil)
    place.finish(page.id)
    #expect(try await waitFor { place.tabs[page.id] == nil && place.tabs.front == start })

    app.workbench.showPanel("files")
    #expect(try await waitFor { !place.folders.onScreen })   // out of sight, GitHub isn't asked
    app.workbench.showPanel(BrowserPlace.panel)
    #expect(try await waitFor { place.folders.onScreen })
}

/// A folder of issues: a project's, and those assigned to the user in every project.
@MainActor @Test func aFolderOfIssuesFollowsThem() async throws {
    let rig = try AskRig(), place = rig.place, app = rig.app
    defer { rig.window.orderOut(nil) }
    func issue(_ number: Int, for assignees: [String] = []) -> GitHub.Issue {
        GitHub.Issue(
            number: number, title: "Issue \(number)", body: "", url: "https://github.com/o/r/issues/\(number)",
            labels: [], assignees: assignees, state: "OPEN")
    }
    func menu() -> NSMenu? {
        place.side.addMenu().items.first { $0.title == "New Folder of Open Issues" }?.submenu
    }
    let live = try #require(menu())
    live.performActionForItem(at: try #require(live.items.firstIndex { $0.title == "Atlas" }))
    let folder = try #require(place.tabs.groups.first)
    #expect(folder.live == .init(project: "r1", issues: true) && menu()?.items.last?.isEnabled == false)
    #expect(place.folders.note(folder, count: 0) == nil)
    app.land(IssuesEvent(repo: "r1", error: "no network"))
    #expect(place.folders.note(folder, count: 0)?.why == "no network")
    app.land(PRsEvent(repo: "r1", prs: [pull(1)]))   // isn't for this folder
    app.land(IssuesEvent(repo: "r1", issues: [issue(4), issue(3, for: ["me"])]))
    func titles(_ folder: String) -> [String] { place.tabs.pages.filter { $0.group == folder }.map(\.title) }
    #expect(try await waitFor { titles(folder.id) == ["Issue 4", "Issue 3"] })
    let four = try #require(place.tabs.pages.first { $0.title == "Issue 4" })
    #expect(place.folders.isIssue(four) && place.folders.pull(four) == nil)

    let mine = LiveFolders.issues([issue(4), issue(3, for: ["me", "ann"]), issue(2, for: ["bob"])], for: "me")
    #expect(mine.map(\.number) == [3])
    app.land(IssuesEvent(repo: "r1", issues: []))
    #expect(try await waitFor { titles(folder.id).isEmpty })
    #expect(place.folders.note(folder, count: 0)?.words == "None open")
}
