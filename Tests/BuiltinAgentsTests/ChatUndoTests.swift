import Agents
import AppKit
import Core
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit

// Which answers offer Undo Turn, and what it takes back.

private func kept(
    _ id: String, _ second: Double, _ tree: String, _ end: String?, databases: Bool? = false
) -> SessionTurns.Mark {
    .init(
        id: id, session: "a", tree: tree, head: nil, folder: "/p", prompt: "", at: Date(timeIntervalSince1970: second),
        endTree: end, databases: databases)
}
/// What an answer from 100 is asked of, to a message sent after the answer from 50.
private let answer = ChatAnswer(
    ended: Date(timeIntervalSince1970: 100), began: nil, after: Date(timeIntervalSince1970: 50))

/// It takes back all that came of the user's message: a sentence the agent adds by itself, once woken, is no turn of
/// theirs. When that is nothing, or there is no copy to go back to, it isn't offered.
@Test(
    arguments: [
        ([kept("mine", 60, "a", "b")], "mine"),
        ([kept("mine", 60, "a", "a")], nil),
        ([kept("mine", 60, "a", "a", databases: true)], "mine"),
        ([kept("mine", 60, "a", nil, databases: nil)], "mine"),   // kelpd missed its end, so it may have
        ([kept("woken", 80, "b", "b"), kept("mine", 60, "a", "b")], "mine"),
        ([kept("woken", 80, "a", "b"), kept("mine", 60, "a", "a")], "mine"),
        ([kept("woken", 80, "b", "b"), kept("mine", 60, "a", "a")], "mine"),   // by a command it left running
        ([kept("woken", 80, "b", "a"), kept("mine", 60, "a", "b")], nil),   // it took it back itself
        ([kept("woken", 80, "a", "a", databases: true), kept("mine", 60, "a", "a")], "mine"),
        // The turns around it are others'
        ([kept("next", 120, "b", "c"), kept("mine", 60, "b", "b"), kept("before", 40, "a", "b")], nil),
        ([kept("next", 120, "b", "c"), kept("before", 40, "a", "b")], nil),
        // Kelp keeps twenty: woken as often as that, the first may be gone
        ((60..<80).reversed().map { kept("\($0)", Double($0), "a", "b") }, nil),
        ((61..<80).reversed().map { kept("\($0)", Double($0), "a", "b") } + [kept("before", 40, "a", "a")], "61")
    ] as [([SessionTurns.Mark], String?)])
func undoTakesBackAllSinceTheMessage(kept: [SessionTurns.Mark], undone: String?) {
    #expect(answer.undoes(kept)?.id == undone)
}

private func turn(_ id: String, _ role: SessionConversation.Role, _ second: Double, ended: Double? = nil)
    -> ChatModel.Turn
{
    var turn = ChatModel.Turn(id: id, role: role, text: id, at: Date(timeIntervalSince1970: second))
    turn.ended = ended.map(Date.init(timeIntervalSince1970:))
    return turn
}

/// A turn before it that failed, or whose agent was killed, has no end of its own. It stays, with what the user did by
/// hand after it. A snapshot is dated a moment before its message, or after.
@Test(
    arguments: [
        ([turn("a", .user, 10), turn("work", .did, 12)], 10.1),
        ([turn("a", .user, 10), turn("said", .agent, 12, ended: 40), turn("work", .did, 41)], 9.9),
        ([turn("a", .user, 10), turn("work", .did, 12), turn("b", .user, 50)], 50.2),   // killed before it did anything
        ([turn("a", .user, 10)], 10.3), ([], nil)
    ] as [([ChatModel.Turn], Double?)], [99.8, 100.2])
func undoLeavesATurnThatFailedBefore(failed: ([ChatModel.Turn], copy: Double?), copy: Double) throws {
    let turns = failed.0 + [turn("next", .user, 100), turn("done", .did, 101), turn("answer", .agent, 105, ended: 110)]
    let answer = try #require(ChatAnswer.all(turns, working: false)["answer"])
    let kept = [kept("next", copy, "b", "c")] + (failed.copy.map { [kept("failed", $0, "a", "b")] } ?? [])
    #expect(answer.undoes(kept)?.id == "next")
}

/// Messages that went at once are one turn, whose copy is from before the first.
@Test func messagesSentAtOnceAreUndoneTogether() throws {
    let turns = [turn("a", .user, 100), turn("b", .user, 100.4), turn("answer", .agent, 105, ended: 110)]
    let answer = try #require(ChatAnswer.all(turns, working: false)["answer"])
    #expect(answer.undoes([kept("both", 100.1, "a", "b")])?.id == "both")
}

/// A turn that was at work as the turns were read isn't said to have changed something before its end is read too.
@MainActor @Test func whatATurnChangedIsntGuessed() {
    let model = ChatModel(id: "a", app: BareApp().app)
    model.turnsKept = [kept("now", 60, "b", nil, databases: nil), kept("before", 40, "a", "b")]
    var said = ChatModel.Turn(id: "said", role: .agent, text: "Done.")
    said.ended = Date(timeIntervalSince1970: 100)
    let asked = ChatModel.Turn(id: "asked", role: .user, text: "Go", at: Date(timeIntervalSince1970: 50))
    model.show(.init(turns: [asked, said], more: false, known: true))
    #expect(model.isOver && model.turnsKept.map(\.id) == ["before"])
}

extension OneAtATime {
    /// The page reads what each turn changed as the agent comes to rest, its snapshot waited for. A file is changed,
    /// the agent adds a sentence once woken, and answers two more messages without a change.
    @Test func anAnswerThatChangedSomethingCanBeUndone() async throws {
        let rig = try await AppRig(files: ["a.txt": "one\n"])
        defer { rig.done() }
        let agents = rig.root.appendingPathComponent("agents")
        try Paths.ensure(agents)
        try JSONEncoder().encode(AgentManifest(id: "stand", name: "Stand-in", command: "/bin/cat"))
            .write(to: agents.appendingPathComponent("stand.json"))
        let chat = try #require(await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, agent: "stand")))
        rig.app.upsert(chat)
        let live = try #require(rig.daemon.sessions.existing(chat.id)), model = ChatModel(id: chat.id, app: rig.app)
        let page = NSHostingView(
            rootView: ChatView(model: model, watched: Watched(.conversation, in: rig.app), field: ChatField.Handle()))
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 500, height: 400), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page
        /// One turn, read once it is over, and when it ended.
        func turn(_ count: Int, saves text: String? = nil) async throws -> Date {
            live.hook(.working)
            await live.turnWorkDone()
            if let text { try rig.write("a.txt", text) }
            live.hook(.done)
            #expect(try await waitFor(20) { model.turnsKept.count == count && model.turnsKept[0].endTree != nil })
            return Date()
        }
        _ = try await turn(1, saves: "two\n")
        let woken = ChatAnswer(ended: try await turn(2), began: nil)
        let second = ChatAnswer(ended: try await turn(3), began: nil, after: woken.ended)
        #expect(model.ways(from: woken).map(\.title) == ["Undo Turn…"] && model.ways(from: second).isEmpty)
        let undone = try #require(woken.undoes(model.turnsKept))
        #expect(try await rig.client.call(SessionTurnUndo(id: chat.id, turn: undone.id)).files == ["a.txt"])
        // The turn says that its files went back, and is offered no Undo, until that is redone.
        let work = ChatFold(open: [ChatModel.Turn(id: "did", role: .did, text: "", at: undone.at + 0.01)])
        let plan = try await rig.client.call(SessionTurnUndo(id: chat.id, turn: undone.id))
        #expect(!model.isPutBack(work))
        let back = try await rig.client.call(
            SessionTurnUndo(id: chat.id, turn: undone.id, apply: true, state: plan.state))
        rig.app.turnsPutBack += 1
        #expect(try await waitFor { model.isPutBack(work) && model.ways(from: woken).isEmpty })
        #expect(model.turnsKept.map(\.undone) == [undone.id, undone.id, undone.id])   // the later ones went with it
        _ = try await rig.client.call(SessionTurnRedo(id: chat.id, turn: undone.id, state: back.state))
        rig.app.turnsPutBack += 1
        #expect(try await waitFor { !model.isPutBack(work) && model.ways(from: woken).count == 1 })
        func beginsAndEnds() {   // before the page is drawn again: the main thread waits until both events are here
            live.hook(.working)
            live.hook(.done)
            _ = DispatchSemaphore(value: 0).wait(timeout: .now() + 0.5)
        }
        beginsAndEnds()
        #expect(try await waitFor(20) { model.turnsKept.count == 4 && model.turnsKept[0].endTree != nil })
    }
}
