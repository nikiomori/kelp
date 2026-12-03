import AppKit
import Core
import Foundation
import GitKit
import TestSupport
import Testing

@testable import BuiltinGit
@testable import KelpKit

@MainActor private func texts(_ v: NSView) -> [String] {
    var out: [String] = []
    if let t = v as? NSTextField, !t.stringValue.isEmpty, !t.isHidden { out.append(t.stringValue) }
    for s in v.subviews where !s.isHidden { out += texts(s) }
    return out
}

/// The folder's name as GitHub takes it: what a repository name can't hold becomes "-".
@MainActor @Test(arguments: [("kelp", "kelp"), ("My Notes", "My-Notes"), ("app.v2_x", "app.v2_x"), ("café", "caf-")])
func aFoldersNameBecomesTheRepositorysName(folder: String, name: String) {
    #expect(PublishSheet.repoName(folder) == name)
}

/// Where a branch stands in the popover: a repository with no remote says it isn't on GitHub, and how many commits.
@MainActor @Test(arguments: [(2, "Not on GitHub yet · 2 commits"), (1, "Not on GitHub yet · 1 commit")])
func theBranchPopoverSaysARepositoryIsntOnGitHub(commits: Int, line: String) {
    #expect(SyncPopover.standing(upstream: nil, ahead: 0, behind: 0, hasRemote: false, unpublished: commits) == line)
}

@MainActor @Suite(.serialized) struct PublishSheetTests {
    /// Return publishes with nothing typed: the project folder's name, the signed-in account (its organisations after
    /// a line), private. The note says what will happen; a name GitHub has already sits under its field, in red.
    @Test func theSheetAsksForANameAnOwnerAndWhoCanSeeIt() async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let sheet = PublishSheet(app: rig.app, wid: rig.workspace.id, branch: "main")
        sheet.buildForm(["ada", "acme-labs"])
        #expect(sheet.name.stringValue == "repo")
        #expect(sheet.owner.itemArray.map { $0.isSeparatorItem ? "—" : $0.title } == ["ada", "—", "acme-labs"])
        #expect(sheet.privately.state == .on && sheet.publicly.state == .off)
        #expect(sheet.publish.keyEquivalent == "\r")
        let view = try #require(sheet.panel.contentView)
        #expect(texts(view).contains("Creates github.com/ada/repo, adds it as origin and pushes main."))
        sheet.publicly.performClick(nil)
        #expect(sheet.privately.state == .off && sheet.publicly.state == .on)
        sheet.owner.selectItem(withTitle: "acme-labs")
        sheet.owner.sendAction(sheet.owner.action, to: sheet.owner.target)
        #expect(texts(view).contains("Creates github.com/acme-labs/repo, adds it as origin and pushes main."))
        // What went wrong stays in the sheet, in red, and the form is back on: here a remote came meanwhile.
        try rig.git("remote", "add", "origin", rig.root.appendingPathComponent("elsewhere").path)
        sheet.go()
        #expect(try await waitFor { sheet.publish.isEnabled && sheet.note.textColor == .textRed })
        #expect(sheet.note.stringValue == "This repository already has a remote: push to it instead.")
        // A name GitHub already has is said under its field, whose edge turns red, and typing clears it.
        sheet.failed("ada/repo already exists on GitHub.")
        #expect(texts(view).contains("ada/repo already exists on GitHub.") && sheet.name.layer?.borderWidth == 1)
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        #expect(!texts(view).contains("ada/repo already exists on GitHub.") && sheet.name.layer?.borderWidth == 0)
    }

    /// gh not installed or not signed in: the sheet says which, shows the command, and its button runs it.
    @Test(arguments: [
        ("gh auth login", "Sign in to GitHub first", "Sign In in Terminal"),
        ("brew install gh", "Install the GitHub CLI first", "Install in Terminal")
    ])
    func withoutGhTheSheetOffersItsFix(fix: String, title: String, button: String) async throws {
        let rig = try await AppRig(files: ["kept.txt": "a\n"])
        defer { rig.done() }
        let sheet = PublishSheet(app: rig.app, wid: rig.workspace.id, branch: "main")
        sheet.buildSetup(fix)
        let shown = texts(try #require(sheet.panel.contentView))
        #expect(shown.contains(title) && shown.contains(fix) && sheet.publish.title == button)
    }
}
