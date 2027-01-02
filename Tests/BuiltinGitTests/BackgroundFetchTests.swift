import AppKit
import Core
import Foundation
import GitKit
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinGit
@testable import Daemon
@_spi(Window) @testable import KelpKit

/// Kelp's background fetch, against a real daemon and a real remote: what it brings, how a failure shows, and when it
/// holds back.
extension AppOfItsOwn {
    /// A remote another clone pushed to, with the rig's main branch on it.
    private func remote(_ rig: AppRig) throws -> (bare: String, other: String) {
        let bare = tmp().path, other = tmp().path
        try Git.run(["init", "-q", "--bare", "-b", "main"], cwd: bare, remotes: .none)
        try rig.git("remote", "add", "origin", bare)
        try rig.git("push", "-q", "-u", "origin", "main")
        try Git.run(["clone", "-q", bare, other], cwd: tmp().path, remotes: .none)
        for args in [["-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "theirs"]] {
            try Git.run(args, cwd: other, remotes: .none)
        }
        try Git.run(["push", "-q"], cwd: other, remotes: .none)
        return (bare, other)
    }

    /// A fetch brings the chip's counts without a click. One that fails says so quietly: a word in the popover's line
    /// and in the branch chip's tooltip, and after an hour a grey mark at the chip's end.
    @Test func aBackgroundFetchBringsTheCountsAndFailsQuietly() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        _ = try remote(rig)
        rig.app.extensions.reload()
        let fetch = BackgroundFetch.of(rig.app), wid = rig.workspace.id
        var now = Date()
        fetch.clock = { now }
        await fetch.pass()
        #expect(try await rig.client.call(GitBranches(id: wid)).behind == 1)   // the chip's ↓1, without a click
        #expect(fetch.trouble(wid) == nil && fetch.chip(wid) == nil)

        try rig.git("remote", "set-url", "origin", "https://nonexistent.invalid/r.git")
        await fetch.pass()   // not five minutes yet: nothing runs
        #expect(fetch.trouble(wid) == nil)
        now += BackgroundFetch.every
        await fetch.pass()
        #expect(fetch.trouble(wid)?.kind == .offline)
        // A word in the popover's line and the chip's tooltip, no mark yet.
        let chip = try #require(fetch.chip(wid))
        #expect(chip.said.hasSuffix("— offline") && chip.said.hasPrefix("fetched") && chip.mark == nil, "\(chip)")
        let popover = SyncPopover(app: rig.app, worktree: wid)
        rig.show(popover, 320, 400)
        popover.update()
        #expect(popover.fetched.stringValue.hasSuffix("offline"), "\(popover.fetched.stringValue)")
        let info = BranchInfo(
            current: "main", head: "abc1234", local: ["main"], remote: ["origin/main"], upstream: "origin/main",
            ahead: 2, behind: 0, merging: false)
        rig.app.land(GitEvent(worktree: rig.app.gitKey(wid), branches: info))
        rig.app.workbench.mainWorkspaceId = wid   // as the editor area on screen sets it
        let bar = WindowBar(app: rig.app)
        @MainActor func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        @MainActor func branchChip() throws -> NSButton {
            try #require(all(bar).compactMap { $0 as? NSButton }.first { $0.toolTip?.hasPrefix("main") == true })
        }
        @MainActor func marks() throws -> Int {
            let title = try branchChip().attributedTitle
            var count = 0
            title.enumerateAttribute(.attachment, in: NSRange(location: 0, length: title.length)) { v, _, _ in
                if v != nil { count += 1 }
            }
            return count
        }
        let tip = try branchChip().toolTip ?? ""
        #expect(tip.contains(" · fetched") && tip.hasSuffix("— offline"), "\(tip)")
        let before = try marks()
        // After an hour of failures, the grey mark at the chip's end.
        now += BackgroundFetch.markAfter
        await fetch.pass()
        #expect(fetch.chip(wid)?.mark == "wifi.slash")
        #expect(try await waitFor { (try? marks()) == before + 1 })
        // Off in Settings: nothing of it shows, and nothing runs.
        rig.app.settings.set(SettingKeys.fetchInBackground, false)
        now += BackgroundFetch.every
        await fetch.pass()
        #expect(fetch.trouble(wid) == nil)
    }

    /// A fetch has git read again in the project's folders only when a branch moved since the fetch before it. One that
    /// moved in a linked worktree's terminal counts: that folder shows nothing of it. What git failed at is tried again,
    /// and all folders are read every quarter of an hour, and when the daemon doesn't say what moved.
    @Test func aFetchReadsGitAgainOnlyWhenABranchMoved() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        _ = try remote(rig)
        let side = try await rig.client.call(
            WorktreeCreate(repoId: rig.project.id, branch: "side", tabs: false, setup: false)
        ).worktree
        rig.app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
        let watches = rig.daemon.watches, key = Watches.Key(topic: .git, key: side.id)
        let reads = { watches.reads.withLock { $0?[key] ?? 0 } }
        watches.reads.withLock { $0 = [:] }
        // Read only when asked, not when its files change: the checkout's own events may still be on their way.
        watches.reading.withLock { reading in
            guard let topic = reading.topic else { return }
            reading.topic = { Watches.Topic(read: topic($0).read) }
        }
        rig.app.watch(.git, side.id)
        #expect(try await waitFor { rig.app.latest(GitEvent.self, side.id)?.branches != nil })
        let fetch = BackgroundFetch.of(rig.app)
        var now = Date()
        fetch.clock = { now }
        await fetch.pass()
        #expect(try await waitFor { reads() == 2 })   // the first has no fetch before it to compare with

        now += BackgroundFetch.every
        await fetch.pass()   // nothing came
        #expect(fetch.fetches == 2)   // it counts all the same: "fetched … ago" is read again
        try Git.run(["commit", "-q", "--allow-empty", "-m", "an agent's"], cwd: side.path, remotes: .none)
        let head = try Git.line(["rev-parse", "--short", "HEAD"], cwd: side.path, remotes: .none)
        now += BackgroundFetch.every
        await fetch.pass()
        #expect(try await waitFor { rig.app.latest(GitEvent.self, side.id)?.branches?.head == head })
        #expect(reads() == 3)

        // From here on the fetches are told of, not made.
        func fetched(_ refs: String?) { fetch.finished(rig.project.id, QuietFetch(ran: true, refs: refs)) }
        fetched("others")
        #expect(try await waitFor { reads() == 4 })
        let read = try #require(rig.app.latest(GitEvent.self, side.id))
        var uncounted = read, short = read   // in a folder of two repositories, one that couldn't be read
        uncounted.stats = nil
        (short.repos, short.repoBranches) = (["be", "fe"], ["be": try #require(read.branches)])
        let failed = [GitEvent(worktree: side.id, error: "Resource temporarily unavailable"), uncounted, short]
        for (index, event) in failed.enumerated() {
            rig.app.land(event)
            fetched("others")
            #expect(try await waitFor { reads() == 5 + index })
        }
        rig.app.land(read)
        now += BackgroundFetch.readEvery - 1
        fetched("others")
        now += 1
        fetched("others")   // the first of these two has nothing read
        #expect(try await waitFor { reads() == 8 })
        for count in 9...10 {   // an older daemon never says
            fetched(nil)
            #expect(try await waitFor { reads() == count })
        }
    }

    /// A remote that wants a sign-in isn't asked every five minutes: the background waits for a fetch by hand.
    @Test func aSignInWaitsForAFetchByHand() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let (bare, _) = try remote(rig), fetch = BackgroundFetch.of(rig.app), wid = rig.workspace.id
        var now = Date()
        fetch.clock = { now }
        // ssh that a key can't get into, as git@ hosts answer.
        try rig.git(
            "config", "core.sshCommand",
            "sh -c 'echo \"git@example.com: Permission denied (publickey).\" >&2; exit 255' --")
        try rig.git("remote", "set-url", "origin", "git@example.com:o/r.git")
        await fetch.pass()
        #expect(fetch.trouble(wid)?.kind == .signIn && fetch.trouble(wid)?.host == "example.com")
        #expect(
            BackgroundFetch.words(try #require(fetch.trouble(wid)), inPopover: true)
                == "example.com wants a sign-in, press Fetch")
        try rig.git("remote", "set-url", "origin", bare)   // the sign-in fixed elsewhere
        now += BackgroundFetch.every
        await fetch.pass()
        #expect(fetch.trouble(wid)?.kind == .signIn)   // not asked again
        #expect(await GitSync.run(rig.app, wid, [.fetch]) == nil)
        #expect(fetch.trouble(wid) == nil)
    }

    /// A project with a pull or push under way is left alone, and a pull by hand waits for a background fetch that
    /// runs.
    @Test func aBackgroundFetchKeepsOutOfAPullsWay() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        _ = try remote(rig)
        let fetch = BackgroundFetch.of(rig.app), wid = rig.workspace.id
        GitSync.state(rig.app).running[wid] = .init(title: "Pulling…", op: .pull)
        await fetch.pass()
        #expect(try await rig.client.call(GitBranches(id: wid)).behind == 0)
        GitSync.state(rig.app).running[wid] = nil

        try rig.git(
            "config", "core.sshCommand",
            "sh -c 'sleep \(0.3 * testSlowness); echo \"ssh: Could not resolve hostname example.com\" >&2; exit 255' --"
        )
        try rig.git("remote", "set-url", "origin", "git@example.com:o/r.git")
        let background = Task { await fetch.pass() }
        #expect(try await waitFor { !fetch.running.isEmpty })
        await fetch.settle(wid)
        #expect(fetch.trouble(wid)?.kind == .offline)   // it ended before settle returned
        await background.value
    }
}
