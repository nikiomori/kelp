import Agents
import AppKit
import Foundation
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Core
@_spi(Window) @testable import KelpKit

// The card that says agents on this Mac have a newer version, and updates them.

private func row(_ id: String, _ state: UpdateOffer.State = .offered) -> UpdateOffer.Row {
    .init(id: id, name: id.capitalized, program: id, command: "\(id) update", from: "1.0.0", to: "1.1.0", state: state)
}

/// An agent is offered while a newer version is out, once for each version, and only when it has a command to update it
/// and doesn't update itself.
@MainActor
@Test(
    arguments: [
        ("codex", "0.166.0", "0.180.0", [:], true),
        ("codex", "0.180.0", "0.180.0", [:], false),
        ("codex", "0.166.0", nil, [:], false),
        ("codex", nil, "0.180.0", [:], false),
        ("codex", "0.166.0", "0.180.0", ["codex": "0.180.0"], false),   // the card was closed on this version
        ("codex", "0.166.0", "0.181.0", ["codex": "0.180.0"], true),   // a newer one since
        ("claude", "2.1.0", "2.2.0", [:], false),   // updates itself
        ("antigravity", "1.0.0", "1.1.0", [:], false)   // so does this one: it has no command
    ] as [(String, String?, String?, [String: String], Bool)])
func anAgentIsOfferedOnceForEachVersion(
    id: String, version: String?, latest: String?, seen: [String: String], offered: Bool
) {
    let rows = UpdateOffer.rows(
        [AgentsVersions.Item(id: id, version: version, latest: latest)], agents: AgentManifest.presets, seen: seen)
    #expect(rows.map(\.id) == (offered ? [id] : []))
}

/// A check is complete once every agent on this Mac that Kelp could offer said both its versions.
@MainActor
@Test(
    arguments: [
        ([], true), ([("codex", "1.0.0", "1.0.0")], true),
        ([("codex", "1.0.0", "1.0.0"), ("grok", "1.0.0", nil)], false),   // its page didn't load
        ([("codex", nil, "1.0.0")], false),   // it was slow to start
        ([("claude", nil, nil), ("antigravity", "1.0.0", nil)], true),   // they update themselves
        ([("hermes", "1.0.0", nil)], true)   // nothing says which is newest
    ] as [([(String, String?, String?)], Bool)])
func aCheckIsCompleteWhenEveryAgentAnswered(items: [(String, String?, String?)], complete: Bool) {
    let versions = items.map { AgentsVersions.Item(id: $0.0, version: $0.1, latest: $0.2) }
    #expect(UpdateOffer.complete(versions, agents: AgentManifest.presets) == complete)
}

/// The agents are checked once a day, and again after a day whichever way the clock went.
@MainActor
@Test(arguments: [(nil, true), (0, false), (86000, false), (86400, true), (-3600, false), (-90000, true)])
func agentsAreCheckedOnceADay(ago: Double?, due: Bool) {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(UpdateNotices.due(checked: ago.map { now.timeIntervalSince1970 - $0 }, now: now) == due)
}

/// A check that an agent didn't answer is made again in an hour, not the next day.
@MainActor
@Test(arguments: [(true, 3600, false), (true, 86400, true), (false, 3500, false), (false, 3600, true)])
func anIncompleteCheckIsMadeAgainInAnHour(complete: Bool, later: Double, due: Bool) {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let mark = UpdateNotices.mark(now, complete: complete)
    #expect(UpdateNotices.due(checked: mark, now: now + later) == due)
}

/// Agents update one at a time, one asked for meanwhile takes its turn, and one that fails doesn't stop the rest.
@MainActor @Test func agentsUpdateOneAfterAnother() async throws {
    var at = 0, most = 0, order: [String] = [], ended: [String] = []
    let offer = UpdateOffer([row("a"), row("b"), row("c")]) { row in
        at += 1
        most = max(most, at)
        order.append(row.id)
        await mainActorTurns()
        at -= 1
        return row.id != "b"
    }
    offer.ended = { ended.append("\($0.id) \($0.state)") }
    offer.update(["b", "c"])
    offer.update(["a", "b"])   // b waits already
    #expect(offer.rows.map(\.state) == [.waiting, .waiting, .waiting])
    #expect(try await waitFor { ended.count == 3 })
    #expect(most == 1 && order == ["a", "b", "c"])
    #expect(ended == ["a updated", "b failed", "c updated"] && !offer.finished)
    offer.remove("b")   // it goes on in a terminal tab
    #expect(offer.finished)
}

/// The card's title follows what is left to do.
@MainActor
@Test(
    arguments: [
        ([.offered], "A update available"), ([.updating], "A"), ([.failed], "A"),
        ([.offered, .updating], "2 agent updates available"), ([.updated, .waiting], "Updating 2 agents"),
        ([.updated, .failed], "Updates that failed: 1 of 2"), ([.updated, .updated], "Agents are up to date")
    ] as [([UpdateOffer.State], String)])
func theUpdateCardsTitleSaysWhatIsLeft(states: [UpdateOffer.State], title: String) {
    #expect(UpdateCard.title(zip(["a", "b"], states).map { row($0, $1) }) == title)
}

/// Under an agent's name: its versions, then how its update goes and how many open chats still run the one before.
@MainActor
@Test(
    arguments: [
        (.offered, 2, "1.0.0 → 1.1.0"), (.waiting, 0, "Waiting for its turn"), (.updating, 0, "Updating to 1.1.0…"),
        (.updated, 0, "Updated to 1.1.0"), (.updated, 2, "Updated · 2 open chats still on 1.0.0"),
        (.failed, 2, "Couldn’t update")
    ] as [(UpdateOffer.State, Int, String)])
func anUpdatesRowSaysHowItGoes(state: UpdateOffer.State, chats: Int, words: String) {
    #expect(UpdateCard.words(row("a", state), chats: chats) == words)
}

/// Only chats running now are on the version before: a paused one starts as the new version.
@MainActor @Test func aPausedChatIsNotOnTheOldVersion() {
    let app = AppModel(builtins: [])
    app.sessions = [
        Session(cwd: "/tmp", command: "codex", agent: "codex", status: .working),
        Session(cwd: "/tmp", command: "codex", agent: "codex", status: .done),
        Session(cwd: "/tmp", command: "codex", agent: "codex", status: .paused),
        Session(cwd: "/tmp", command: "codex", agent: "codex", status: .exited),
        Session(cwd: "/tmp", command: "pi", agent: "pi", status: .working)
    ]
    #expect(UpdateCard.chats("codex", app) == 2)
}

/// When a fourth banner comes, the oldest that would leave by itself makes room, and one that waits for an answer goes
/// only when all of them do. The newest, first in the list, always stays.
@MainActor
@Test(
    arguments: [
        ([false, false, false], []), ([false, false, false, false], [3]), ([false, false, false, true], [2]),
        ([false, true, true, true], [3]), ([true, true, false, true], [2])
    ] as [([Bool], [Int])])
func aBannerThatStaysIsNotPushedOut(staying: [Bool], leave: [Int]) {
    #expect(Banner.leaving(staying, most: 3) == leave)
}

/// Whether a window has a label with these words.
@MainActor private func says(_ words: String) -> Bool {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    return NSApp.windows.compactMap(\.contentView).flatMap(all).contains { ($0 as? NSTextField)?.stringValue == words }
}

extension OneAtATime {
    /// Closing the card is an answer for the versions on it, except for an agent already updated, and the next check is
    /// a day away. A failure that comes after the card closed is said in a banner.
    @Test func closingTheCardIsForTheseVersions() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        let notices = UpdateNotices(app: rig.app)
        var fail: CheckedContinuation<Void, Never>?
        let offer = UpdateOffer([row("codex"), row("pi"), row("opencode")]) { row in
            if row.id == "pi" { await withCheckedContinuation { fail = $0 } }
            return row.id == "codex"
        }
        window.orderFrontRegardless()   // a banner shows in a window on screen
        defer { window.orderOut(nil) }
        notices.show(offer)
        offer.update(["codex", "pi"])
        #expect(try await waitFor { fail != nil })
        #expect(rig.app.uiState[UpdateNotices.seenKey] == nil, "nothing is answered while the card shows")
        while Banner.showing { Banner.dismissTop() }   // other tests' banners may be over it
        #expect(rig.app.uiState[UpdateNotices.seenKey] == .object(["pi": "1.1.0", "opencode": "1.1.0"]))
        #expect(!UpdateNotices.due(checked: rig.app.uiState[UpdateNotices.checkedKey]?.number))
        #expect(!says("Couldn’t update Pi"))
        fail?.resume()
        #expect(try await waitFor { says("Couldn’t update Pi") })
        while Banner.showing { Banner.dismissTop() }
    }

    /// An agent counts as updated when it says so itself: a command that ends well may have updated another copy.
    @Test(arguments: [
        ("echo 1.1.0 > version", true), ("true", false), ("echo 1.1.0 > version; false", false),
        ("echo 1.2.0 > version", true)
    ])
    func anAgentIsUpdatedWhenItsVersionSaysSo(command: String, updated: Bool) async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let folder = rig.root.path, program = folder + "/agent"
        try "1.0.0\n".write(toFile: folder + "/version", atomically: true, encoding: .utf8)
        try "#!/bin/sh\ncat \(folder)/version\n".write(toFile: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
        let row = UpdateOffer.Row(
            id: "agent", name: "Agent", program: program, command: "cd \(folder) && { \(command); }", from: "1.0.0",
            to: "1.1.0")
        #expect(await UpdateNotices.update(row, rig.app) == updated)
    }

    /// The update runs with the PATH that finds the agent: with an npm in two folders, another order updates a copy
    /// nobody runs.
    @Test func anUpdateRunsWithThePathThatFindsTheAgent() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        let file = rig.root.appendingPathComponent("path")
        let row = UpdateOffer.Row(
            id: "agent", name: "Agent", program: "agent", command: "printf %s \"$PATH\" > '\(file.path)'",
            from: "1.0.0", to: "1.1.0")
        _ = await UpdateNotices.update(row, rig.app)
        let agents = try #require(await rig.app.quiet(ProcessRun(argv: ["/usr/bin/printenv", "PATH"]))).stdout
        #expect(try String(contentsOf: file, encoding: .utf8) == agents.trimmingCharacters(in: .newlines))
    }
}
