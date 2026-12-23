import Agents
import Core
import Foundation
import Testing

@testable import Daemon

/// A comment whose lines the file no longer has is sent saying so: its numbers and quote are from before, so the agent
/// looks for them instead of going to whatever those lines hold now. One whose lines only moved goes with the new
/// numbers and no such note. One on a package of a lock file has no line, and its
/// quote names the package: it isn't gone.
@Test func aCommentOnLinesThatChangedSinceIsSentAsSuch() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let c = w.c, wt = try await workspace(w, "gone")
    let box = NoteBox()
    c.onNotification = { m, p in box.add(m, p) }
    let s: Session = try await c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "claude-like"]), as: Session.self)
    try await box.attach(c, s.id)
    let file = wt.path + "/a.txt"
    try "one\ntwo\nthree\n".write(toFile: file, atomically: true, encoding: .utf8)
    let moves = try await c.call(CommentAdd(id: wt.id, file: "a.txt", start: 2, quote: "two", text: "moves"))
    let goes = try await c.call(CommentAdd(id: wt.id, file: "a.txt", start: 3, quote: "three", text: "goes"))
    try "new\none\ntwo\nTHREE\n".write(toFile: file, atomically: true, encoding: .utf8)
    let onPackage = DiffComment(
        worktreeId: wt.id, file: "a.txt", startLine: 0, endLine: 0, quote: "react 18.3.1 → 19.1.0", text: "why?")
    let followed = try CommentPlaces.follow([moves, goes, onPackage], in: wt.path, SourceControl.of(w.d))
    #expect(followed.gone == [goes.id] && followed.comments.first?.startLine == 3)
    #expect(try await c.call(CommentSend(id: wt.id, session: s.id)) == 2)
    let note = " (these lines have changed since: they read otherwise now)"
    #expect(try await waitFor { box.output(s.id).contains("a.txt:3\(note)\r\n") })   // left where it was, said so
    #expect(box.output(s.id).contains("a.txt:3\r\n"))   // moved down a line, with no note
}
