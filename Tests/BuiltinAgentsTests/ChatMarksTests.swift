import Agents
import AppKit
import Core
import DesignKit
import EditorKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@testable import Daemon
@_spi(Window) @testable import KelpKit

// Code in the editor's colours, a changed file's lines in the chat, and the marks for the user's messages.

private typealias Turn = SessionConversation.Turn
private func ask(_ text: String) -> Turn { .init(id: text, role: .user, text: text) }

extension OneAtATime {
    /// Agents write a language by its name, its files' ending or another word for it.
    @Test(arguments: [
        ("swift", "Swift"), ("py", "Python"), ("Python", "Python"), ("ts", "TypeScript"), ("tsx", "TSX"),
        ("c#", "C#"), ("cs", "C#"), ("c++", "C++"), ("sh", "Bash"), ("shell", "Bash"), ("yml", "YAML"),
        ("golang", "Go"), ("json", "JSON"), ("objective-c", "Objective-C"), ("text", nil), ("mermaid", nil), ("", nil)
    ])
    func aBlockOfCodesLanguageIsKnown(word: String, name: String?) {
        #expect(CodeGrammar(named: word).map { LanguageName.of($0.id) } == name)
    }

    @Test func codeIsColouredAndKeepsItsWords() {
        let inked = ChatCode.Inked(), code = "let a = 1 // é 👋 one\nlet b = \"two\""
        func colors(_ text: AttributedString) -> Int { Set(text.runs.map(\.foregroundColor)).count }
        let made = inked.text(code, "swift")
        #expect(String(made.characters) == code && inked.id == "swift")
        #expect(colors(made) > 3)   // a keyword, a number, a comment, a string
        let comment = made.runs.first { String(made[$0.range].characters).contains("👋") }
        #expect(comment.map { String(made[$0.range].characters) } == "// é 👋 one")
        #expect(colors(inked.text(code, nil)) == 1 && inked.id == nil)
        #expect(colors(inked.text(code, "mermaid")) == 1)
        let long = String(repeating: "let a = 1\n", count: 1 + ChatCode.Inked.longest / 10)
        #expect(colors(inked.text(long, "swift")) == 1 && inked.id == "swift")
    }

    /// A changed file's lines come from the turn it changed in, not from what is there now.
    @Test func aChangedFileShowsItsLinesInTheChat() async throws {
        let rig = try await AppRig(files: ["a.txt": "one\ntwo\n", "b.txt": "b\n"])
        defer { rig.done() }
        let agents = rig.root.appendingPathComponent("agents")
        try Paths.ensure(agents)
        try JSONEncoder().encode(AgentManifest(id: "stand", name: "Stand-in", command: "/bin/cat"))
            .write(to: agents.appendingPathComponent("stand.json"))
        let session = try #require(await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, agent: "stand")))
        let live = try #require(rig.daemon.sessions.existing(session.id))
        rig.app.upsert(session)
        let file = URL(fileURLWithPath: rig.workspace.path).appendingPathComponent("a.txt")
        for text in ["one\n2\n", "one\n3\n"] {
            live.noteTurn(.working)
            await live.turnWorkDone()
            try text.write(to: file, atomically: true, encoding: .utf8)
            live.noteTurn(.done)
            await live.turnWorkDone()
        }
        let marks = try #require(await rig.app.call(SessionTurns(id: session.id)))
        try #require(marks.count == 2)
        let model = ChatModel(id: session.id, app: rig.app)
        let first = Turn(id: "d", role: .did, text: "", at: marks[1].at)
        let hunks = try #require(await model.changes(in: .init(path: "a.txt", added: 1, removed: 1), of: first))
        #expect(ChatDiff.lines(hunks).map(\.text) == ["  one", "- two", "+ 2"])
        #expect(await model.changes(in: .init(path: "b.txt", added: 1, removed: 0), of: first) == nil)
        let before = Turn(id: "e", role: .did, text: "", at: marks[1].at.addingTimeInterval(-60))
        #expect(await model.changes(in: .init(path: "a.txt", added: 1, removed: 1), of: before) == nil)
    }
}

@Test func linesLeftOutBetweenChangesLeaveASpace() {
    let hunk = Hunk(header: "", oldStart: 1, newStart: 1, lines: ["a", "b"].map { DiffLine(kind: .context, text: $0) })
    #expect(ChatDiff.lines([hunk, hunk]).map(\.skips) == [false, false, true, false])
}

/// ⌥↑ goes to the start of the answer read now, then up a message each time, also from the chat's end, where several
/// show; ⌥↓ goes down, and past the last to the end. Messages that aren't drawn have no place: they are further up.
@Test(
    arguments: [
        ([.above, .above, .below, .below], false, "b", "b", "c"),
        ([.above, .at, .below, .below], false, "b", "a", "c"),
        ([.at, .below, .below, .below], false, "a", "a", "b"),
        ([.above, .above, .above, .below], true, "d", "c", "d"),
        ([.above, .above, .above, .above], true, "d", "d", nil), ([nil, nil, .below, .below], false, "b", "b", "c")
    ] as [([ChatPlaces.Place?], Bool, String, String, String?)])
@MainActor func theMarksGoBetweenMessages(
    places: [ChatPlaces.Place?], atEnd: Bool, now: String, up: String, down: String?
) {
    let ids = ["a", "b", "c", "d"], all = ChatPlaces()
    for case (let id, let place?) in zip(ids, places) { all.put(id, place) }
    #expect(all.now(ids, atEnd: atEnd) == now)
    #expect(all.next(ids, by: -1) == up)
    #expect(all.next(ids, by: 1) == down)
}

/// What isn't drawn around a message far above is over the page or under it, wherever it was before.
@Test @MainActor func theMarksOfWhatIsNotDrawnGoOnFromThere() {
    let ids = ["a", "b", "c", "d"], all = ChatPlaces()
    for (id, place) in zip(ids, [.below, .at, .above, .at] as [ChatPlaces.Place]) { all.put(id, place) }
    all.leaves(ids.map { .turn(ask($0)) }, but: 1..<2)
    #expect(all.now(ids, atEnd: false) == "b" && all.next(ids, by: -1) == "a" && all.next(ids, by: 1) == "c")
}

@Test func aMarkSaysWhatWasAskedAndDone() {
    var did = Turn(id: "d", role: .did, text: "")
    did.files = [.init(path: "/a", added: 1, removed: 0), .init(path: "/b", added: 1, removed: 0)]
    var again = did
    again.id = "e"
    let turns = [
        ask("Why?"), .init(id: "w", role: .agent, text: "Looking."), did, again,
        .init(id: "x", role: .agent, text: "## A failed `upload` kept its slot. It’s freed now.\n\nMore."), ask("And?")
    ]
    let first = ChatMarkCard.Said(turns[0], in: turns), last = ChatMarkCard.Said(turns[5], in: turns)
    #expect(first.asked == "Why?" && first.answered == "A failed upload kept its slot. 2 files changed.")
    #expect(last.asked == "And?" && last.answered.isEmpty)
}
