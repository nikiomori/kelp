import AppKit
import Core
import Testing

@testable import BuiltinAgents
@testable import KelpApp
@testable import KelpDockTile
@testable import KelpKit

private func session(_ status: AgentStatus, unread: Bool = false, parent: String? = nil, agent: String = "claude")
    -> Session
{
    var s = Session(cwd: "/", command: "x", agent: agent, status: status, unread: unread)
    s.parent = parent
    return s
}

@MainActor @Test func theDockIconPutsWhatWantsYouFirst() {
    let cells = DockIcon.cells([session(.working), session(.done, unread: true), session(.error), session(.waiting)])
    #expect(cells == [.asks, .failed, .done, .working])
}

@MainActor @Test func theDockIconLeavesOutWhatNeedsNothing() {
    #expect(DockIcon.cells([session(.idle), session(.exited), session(.done), session(.paused)]).isEmpty)   // done and read
    #expect(DockIcon.cells([session(.done, unread: true, parent: "p")]).isEmpty)   // its result goes to its parent
    #expect(DockIcon.cells([session(.working, agent: "shell")]).isEmpty)   // a terminal, not a chat
    #expect(DockIcon.cells([session(.paused, unread: true)]) == [.done])   // paused with a result you haven't read
}

@MainActor @Test func thePlanOnTheDockIconTurnsAtTheWarningLevel() {
    #expect(LimitWatch.dockFace(79.6, warnAt: 80) == .usage(percent: 80, high: false))   // reads 80, is under it
    #expect(LimitWatch.dockFace(80, warnAt: 80) == .usage(percent: 80, high: true))
    #expect(LimitWatch.dockFace(99, warnAt: nil) == .usage(percent: 99, high: false))   // warnings are off
}

@MainActor @Test func theDockMenuAnswersAPermissionWithoutOpeningKelp() throws {
    _ = testHome
    _ = NSApplication.shared   // reload applies the theme to NSApp
    let app = AppModel(builtins: Builtins.all)
    app.extensions.reload()   // the setting the Dock Icon menu is made from
    app.repos = [Repo(id: "r", name: "kelp", path: "/tmp/kelp-dock")]
    app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: "/tmp/kelp-dock")]
    var asks = session(.waiting)
    asks.worktreeId = "w"
    asks.summary = "Allow npm test?"
    var works = session(.working)
    works.worktreeId = "w"
    app.sessions = [asks, works]
    let menu = DockIcon(app: app).menu()
    let item = try #require(menu.items.first)
    #expect(item.title.contains("Allow npm test?"))
    #expect(item.submenu?.items.map(\.title) == ["Allow", "Deny", "", "Open in Kelp"])
    #expect(menu.items.contains { $0.title == "1 working" && $0.action == nil })
    let icon = try #require(menu.items.first { $0.title == "Dock Icon" }?.submenu)
    #expect(icon.items.map(\.title) == ["App Icon", "Agents", "Plan Usage"])
    #expect(icon.items.first?.state == .on)   // nothing chosen yet: the default, as the strip says it all
}

/// A Dock menu row longer than sixty letters is cut there with "…", the whole of it in its tooltip; a shorter one stays
/// whole, with no tooltip.
@MainActor @Test(arguments: [(letters: 12, cut: false), (60, false), (61, true), (240, true)])
func aLongDockMenuRowIsCutWithItsWholeTextInItsTooltip(letters: Int, cut: Bool) {
    let whole = String(repeating: "a", count: letters)
    let item = DockIcon.fit(NSMenuItem(title: whole, action: nil, keyEquivalent: ""))
    #expect(item.title == (cut ? String(repeating: "a", count: 59) + "…" : whole))
    #expect(item.toolTip == (cut ? whole : nil))
}

/// An agent asking about a long command: its row in the Dock menu is cut, and its tooltip holds the whole question.
@MainActor @Test func anAgentsLongQuestionIsCutInTheDockMenu() throws {
    _ = testHome
    let app = AppModel(builtins: [])
    app.repos = [Repo(id: "r", name: "Atlas", path: "/tmp/kelp-dock-atlas")]
    app.worktrees = [Worktree(id: "w", repoId: "r", branch: "main", path: "/tmp/kelp-dock-atlas")]
    let question = "Allow Bash: npm run test -- --watch=false --coverage --reporter=verbose src/auth/callback.test.ts?"
    var asking = Session(id: "a", worktreeId: "w", cwd: "/", command: "claude", agent: "claude", status: .waiting)
    asking.summary = question
    app.sessions = [asking]
    let row = try #require(DockIcon(app: app).menu().items.first)
    #expect(row.title.count == DockIcon.rowLetters && row.title.hasSuffix("…"))
    #expect(row.toolTip?.contains(question) == true && row.submenu != nil)
}

@MainActor @Test func everyAppIconHasItsPicture() {
    for icon in AppIcon.allCases { #expect(icon.picture?.size.width ?? 0 > 0, "\(icon)") }
    // Braces is the app's own icon, which macOS draws in the icon style chosen in System Settings.
    #expect(AppIcon.braces.dockImage == nil)
    #expect(AppIcon.forest.dockImage != nil)
}

@MainActor @Test func theChosenIconIsKeptForTheNextLaunch() throws {
    let name = "kelp-app-icon-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    #expect(AppIcon.last(in: defaults) == .braces)
    AppIcon.black.keep(in: defaults)
    #expect(AppIcon.last(in: defaults) == .black)
    defaults.set("gone", forKey: AppIcon.key)   // an icon a later Kelp no longer has
    #expect(AppIcon.last(in: defaults) == .braces)
}

@MainActor @Test func theIconWaitsForTheSettings() {
    #expect(DockIcon.choice(AppModel()) == nil)   // else the app's own icon would show before the chosen one
}

@MainActor @Test func theDocksPlugInFindsTheAppsPictures() throws {
    let app = FileManager.default.temporaryDirectory.appendingPathComponent("Kelp-\(UUID().uuidString).app")
    defer { try? FileManager.default.removeItem(at: app) }
    let pictures = app.appendingPathComponent("Contents/Resources/Kelp_KelpKit.bundle/Contents/Resources/AppIcons")
    try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
    try AppIcon.black.picture?.tiffRepresentation?.write(to: pictures.appendingPathComponent("black.png"))
    #expect(DockTilePlugIn.picture("black", in: app) != nil)
    #expect(DockTilePlugIn.picture("braces", in: app) == nil)   // the app's own, which the Dock draws
    #expect(DockTilePlugIn.picture(nil, in: app) == nil)
    #expect(DockTilePlugIn.picture("gone", in: app) == nil)
}
