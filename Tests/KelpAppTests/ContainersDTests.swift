import AppKit
import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import BuiltinFiles
@testable import BuiltinTasks
@_spi(Window) @testable import KelpKit

/// An account's row says whether it is logged in, from what each agent leaves in the account's folder: Codex its
/// auth.json, Claude Code its account named in .claude.json. Another agent's, or an empty folder, isn't.
@MainActor
@Test(arguments: [
    (Session.codexAgent, "auth.json", "{}", true),
    (Session.codexAgent, "config.toml", "", false),
    (Session.claudeAgent, ".claude.json", #"{"oauthAccount": {"emailAddress": "a@b.c"}}"#, true),
    (Session.claudeAgent, ".claude.json", #"{"numStartups": 3}"#, false),
    ("grok", "auth.json", "{}", false)
])
func anAccountSaysWhetherItIsLoggedIn(agent: String, file: String, text: String, loggedIn: Bool) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(!Accounts.loggedIn(agent: agent, dir: dir.path))
    try Data(text.utf8).write(to: dir.appendingPathComponent(file))
    #expect(Accounts.loggedIn(agent: agent, dir: dir.path) == loggedIn)
}

/// A full tab's bar doesn't say the tab's name again: the tab says it. It starts with the facts.
@MainActor
@Test(arguments: [0, 1])
func aFullTabsBarDoesntRepeatItsName(which: Int) {
    let app = AppModel(builtins: [])
    let (view, title): (NSView, String) =
        which == 0
        ? (TasksController(model: TasksModel(app: app)).view, TasksTab.title)
        : (OverviewController(model: OverviewModel(app: app)).view, OverviewTab.title)
    #expect(!labels(in: view).contains(title))
}

@MainActor
private func labels(in view: NSView) -> [String] {
    ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { labels(in: $0) }
}
