import Agents
import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// The questions are sheets on the front window, so the tests that answer one take turns.
extension OneAtATime {
    /// Closing the tab of an agent in the middle of a turn asks first, naming it: Cancel keeps the tab and the session,
    /// Stop and Close closes it and holds the session for Undo.
    @Test(.timeLimit(minutes: 1)) func aWorkingAgentsTabAsksBeforeItCloses() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let (area, window) = shownArea(rig)
        defer { window.orderOut(nil) }
        let s = try await workingAgent(rig)
        let uri = TabURI.session(s.id)
        area.open(uri)
        let id = try #require(area.layout.tab(uri: uri)?.id)

        let (asked, kept) = try await answering(.alertSecondButtonReturn) { await area.closeTabAsking(id) }   // Cancel
        #expect(
            asked.count == 1 && asked[0].contains("Stop “\(rig.app.catalog.displayName(s))” and close it?"), "\(asked)")
        #expect(!kept && area.layout.tab(uri: uri) != nil && rig.app.session(s.id) != nil)

        let (_, closed) = try await answering(.alertFirstButtonReturn) { await area.closeTabAsking(id) }
        #expect(closed && area.layout.tab(uri: uri) == nil && rig.app.onHold[s.id] != nil)
    }

    /// Close Other Tabs over two working agents asks once for both: Cancel closes nothing, and after Close every tab
    /// goes without a question of its own.
    @Test(.timeLimit(minutes: 1)) func tabsClosingTogetherAskOnceForTheirWorkingAgents() async throws {
        let rig = try await AppRig(files: ["a.txt": "a\n"])
        defer { rig.done() }
        let (area, window) = shownArea(rig)
        defer { window.orderOut(nil) }
        let agents = [try await workingAgent(rig), try await workingAgent(rig)]
        let file = TabURI.file(rig.repo + "/a.txt")
        let uris = [file] + agents.map { TabURI.session($0.id) }
        uris.forEach { area.open($0) }
        let others = area.tabs(beside: try #require(area.layout.tab(uri: file)?.id))

        let (asked, back) = try await answering(.alertSecondButtonReturn) { await area.closeTogether(others).count }
        #expect(asked.count == 1 && asked[0].contains("Close 2 tabs? 2 agents are working."), "\(asked)")
        #expect(back == 0 && area.layout.allTabs.map(\.uri) == uris)

        let (again, closed) = try await answering(.alertFirstButtonReturn) { await area.closeTogether(others).count }
        #expect(again.count == 1, "\(again)")   // one question, none per tab
        #expect(closed == 2 && area.layout.allTabs.map(\.uri) == [file])
        for s in agents { #expect(rig.app.onHold[s.id] != nil) }
    }
}

/// A row is the working agents among tabs closing together, and the question their sheet asks; none asks nothing.
@Test(
    arguments: [
        (3, [], nil),
        (
            3, ["Fix login"],
            "Close 3 tabs? 1 agent is working.|“Fix login” is in the middle of a turn. Closing stops its turn.|Close 3 Tabs"
        ),
        (
            2, ["Fix login", "Tests"],
            "Close 2 tabs? 2 agents are working.|“Fix login” and “Tests” are in the middle of a turn. Closing stops their turns.|Close 2 Tabs"
        ),
        (
            5, ["A", "B", "C", "D"],
            "Close 5 tabs? 4 agents are working.|“A”, “B” and 2 more are in the middle of a turn. Closing stops their turns.|Close 5 Tabs"
        )
    ] as [(Int, [String], String?)])
@MainActor func tabsClosingTogetherNameTheirWorkingAgents(tabs: Int, working: [String], words: String?) {
    let ask = EditorArea.stopQuestion(tabs: tabs, working: working)
    #expect(ask.map { [$0.question, $0.detail, $0.action].joined(separator: "|") } == words)
}

/// An editor area in a window on screen, since a window never shown gets no sheet.
@MainActor func shownArea(_ rig: AppRig) -> (EditorArea, NSWindow) {
    _ = NSApplication.shared
    rig.app.extensions.reload()   // the Agents built-in closes a session's tab
    let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
    area.arrangedByHand()
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = area.view
    window.orderFrontRegardless()
    return (area, window)
}

/// An agent session in the middle of a turn, as the daemon sees it: a stand-in agent whose program is a `sleep`, so
/// holding it types into nothing, told by its hook that it works.
@MainActor func workingAgent(_ rig: AppRig) async throws -> Session {
    let agents = rig.root.appendingPathComponent("agents")
    try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
    let standIn = AgentManifest(id: "standin", name: "Stand-in", command: "/bin/sleep", args: ["30"])
    try JSONEncoder().encode(standIn).write(to: agents.appendingPathComponent("standin.json"))
    let s = try #require(await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, agent: "standin")))
    rig.app.upsert(s)
    _ = try await rig.client.call("session.hook", .obj(["id": .string(s.id), "event": "working"]))
    #expect(try await waitFor { rig.app.session(s.id)?.isMidTurn == true })
    return try #require(rig.app.session(s.id))
}

/// Whether a close being answered has ended.
@MainActor private final class Ended { var value = false }

/// Runs `closing`, answers every question it asks with `answer` until it ends, and returns the text of each question
/// and what `closing` returned.
@MainActor private func answering<T: Sendable>(
    _ answer: NSApplication.ModalResponse, _ closing: @escaping @MainActor () async -> T
) async throws -> ([String], T) {
    let ended = Ended(), asking = windowAsking()
    let task = Task { @MainActor in
        defer { ended.value = true }
        return await closing()
    }
    var asked: [String] = []
    while try await waitFor(10, { ended.value || asking() != nil }), !ended.value,
        let window = asking(), let sheet = window.attachedSheet
    {
        asked.append(texts(sheet.contentView))
        window.endSheet(sheet, returnCode: answer)
    }
    return (asked, await task.value)
}

/// The words of a sheet, one text field after another.
@MainActor private func texts(_ view: NSView?) -> String {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    return view.map(all)?.compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }.joined(separator: "|")
        ?? ""
}
