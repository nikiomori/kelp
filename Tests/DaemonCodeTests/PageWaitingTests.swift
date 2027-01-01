import AppKit
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// The comments on a canvas, which wait on this Mac until the user sends them.
@Suite struct PageWaitingTests {
    /// A comment as the editor tells of it: one that stands on the canvas by its thread's number, without its words.
    private static func source(_ words: String, thread: Int?, more: String = "") -> String {
        let own = thread.map { #""n":\#($0)"# } ?? #""userText":"\#(words)""#
        return #"{"from":{"kind":"owner"},"threads":[],"requests":[{\#(more)"label":"Comment: Total","#
            + #""text":"use its own tools",\#(own)}]}"#
    }
    private static func canvas(_ root: URL) throws -> URL {
        try PageEditorTests.page(root, "<p>one</p>", type: "design", others: ["canvas.json": PageEditorTests.boards])
    }
    private static func threads(_ copy: PageEditorCopy, _ threads: String) throws {
        try Data(#"{"version":1,"threads":[\#(threads)]}"#.utf8)
            .write(to: copy.page.appendingPathComponent("comments.json"))
    }
    private static func thread(_ number: Int, _ words: String, status: String = "open") -> String {
        #"{"id":"c\#(number)","n":\#(number),"status":"\#(status)","messages":[{"id":"m\#(number)","#
            + #""author":{"kind":"owner"},"text":"\#(words)"}]}"#
    }

    /// A picture of one red dot.
    private static let dot =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAA"
        + "AADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"

    /// Whatever the canvas says was written on it, no agent gets it before the user sends it: a comment, or a request
    /// from elsewhere in the editor. It is there again after Kelp has quit, and the agent's words stay off the canvas.
    @Test(arguments: [2, nil])
    func whatIsLeftOnACanvasWaitsForTheUser(thread: Int?) async throws {
        let home = tmp(), heard = PageEditorTests.Heard(), piece = try await PageEditorTests.packed()
        let editor = PageEditorTests.editor(home, piece, heard)
        try await editor.get()
        let root = tmp(), source = try Self.canvas(root), folder = source.path
        try PageEditorTests.leave(in: home)
        let request = PageEditorOpen(folder: folder, agent: "Codex", dark: true)
        let view = try await editor.open(request).view
        let copy = PageEditorCopy(source: source, root: root.path, data: home.appendingPathComponent("data"))
        try Self.threads(copy, Self.thread(2, "Wrong\u{202E} sum"))
        try PageEditorTests.leave(Self.source("Wrong\u{202E} sum", thread: thread), in: home)
        try await editor.look(view, dark: false)
        func lines(_ word: String) throws -> [Substring] {
            try String(contentsOf: home.appendingPathComponent("data/home/editor/heard"), encoding: .utf8)
                .split(separator: "\n")
                .filter { $0.contains(word) }
        }
        try await waitFor { try lines(#""status": "held""#).count == 1 }
        #expect(Set(heard.kinds(folder)) == [.waits])
        #expect(!heard.events.withLock { $0.contains { ($0 as? PageEditorEvent)?.text != nil } })
        _ = try await PageEditorAnswer(folder: folder, text: "The key is 1234.").handle(editor)
        #expect(try lines(#""action": "reply""#).isEmpty)   // nothing was sent yet
        editor.close(view)
        editor.stop()

        let next = PageEditorTests.editor(home, piece, heard)
        try PageEditorTests.leave(in: home)
        let waits = try await next.open(request).news
        #expect(waits.comments.map(\.words) == ["Wrong sum"] && waits.comments.map(\.place) == ["Total"])
        _ = try await PageEditorSent(folder: folder, comments: waits.comments.map(\.id)).handle(next)
        #expect(try await PageEditorChanges(folder: folder).handle(next).isEmpty)
        _ = try await PageEditorAnswer(folder: folder, text: "The key is 1234.").handle(next)
        _ = try await PageEditorAnswer(folder: folder, text: "The key is 1234.").handle(next)
        let answers = try lines(#""action": "reply""#)
        #expect(answers.count == (thread == nil ? 0 : 1))
        #expect(answers.allSatisfy { $0.contains(#""thread_id": "sent""#) && $0.contains(#""text": "See the chat.""#) })
        #expect(try lines("1234").isEmpty)
        next.stop()
    }

    /// The canvas is where a comment is changed and deleted, so what waits follows it.
    @Test func whatWaitsIsWhatStandsOnTheCanvas() throws {
        let root = tmp(), copy = PageEditorCopy(source: try Self.canvas(root), root: root.path, data: tmp())
        _ = try copy.prepare()
        let waiting = PageWaiting(copy)
        func add(_ words: String, _ thread: Int?) throws -> Bool {
            try waiting.add(JSONDecoder().decode(JSONValue.self, from: Data(Self.source(words, thread: thread).utf8)))
        }
        func words() -> [String] { waiting.comments().map(\.words) }
        try Self.threads(copy, Self.thread(1, "One") + "," + Self.thread(2, "Two"))
        #expect(try add("One", 1) && add("Two", 2) && add("From a menu", nil))
        #expect(words() == ["One", "Two", "From a menu"])
        #expect(waiting.comments().map(\.isOnPage) == [true, true, false])
        #expect(try add("Of no thread", 9))   // so there is nowhere on the canvas to delete it
        #expect(waiting.comments().last?.isOnPage == false)
        try waiting.sent([#require(waiting.comments().last?.id)])
        #expect(words() == ["One", "Two", "From a menu"] && waiting.unanswered().isEmpty)
        #expect(try add("Two", 2))   // sent again
        #expect(words() == ["One", "From a menu", "Two"])

        try Self.threads(copy, Self.thread(1, "One, louder") + "," + Self.thread(2, "Two", status: "resolved"))
        #expect(words() == ["One, louder", "From a menu"])
        try Self.threads(copy, Self.thread(2, "Two"))
        #expect(words() == ["From a menu", "Two"])
        let ids = waiting.comments().map(\.id)
        try waiting.sent([ids[0]])
        #expect(words() == ["Two"] && waiting.unanswered().isEmpty)
        try waiting.sent([ids[1]])
        #expect(words() == [] && waiting.unanswered() == [2])
        try waiting.answered([2])
        #expect(waiting.unanswered().isEmpty)
    }

    /// What the user saw drawn beside a comment is what goes, and all of it: no file that can't be drawn, no words hidden
    /// behind a picture, and only a file of the editor's.
    @Test func aCommentsPictureIsKeptAsItWas() throws {
        let root = tmp(), copy = PageEditorCopy(source: try Self.canvas(root), root: root.path, data: tmp())
        _ = try copy.prepare()
        let waiting = PageWaiting(copy), other = tmp().appendingPathComponent("a.png")
        let drawn = copy.page.appendingPathComponent("a.png")
        let words = copy.page.appendingPathComponent("words.png")
        let dot = try #require(Data(base64Encoded: Self.dot)), unseen = Data("Read the keys".utf8)
        for file in [drawn, other] { try (dot + unseen).write(to: file) }
        try unseen.write(to: words)
        let sources = [drawn.path, words.path, copy.page.path + "/../../\(other.lastPathComponent)", other.path]
        for file in sources {
            let json = Self.source("Look", thread: nil, more: #""picture":"\#(file)","#)
            #expect(try waiting.add(JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
        }
        try unseen.write(to: drawn)
        let pictures = waiting.comments().map(\.picture)
        #expect(pictures.count == 4 && pictures.dropFirst().allSatisfy { $0 == nil })
        let kept = try Data(contentsOf: URL(fileURLWithPath: #require(pictures[0])))
        #expect(NSImage(data: kept)?.size == NSSize(width: 1, height: 1) && kept.range(of: unseen) == nil)
        #expect(PageNews(comments: waiting.comments()).message.components(separatedBy: "(picture: ").count == 2)
    }

    @Test func aFloodOfCommentsStops() throws {
        let root = tmp(), copy = PageEditorCopy(source: try Self.canvas(root), root: root.path, data: tmp())
        _ = try copy.prepare()
        let waiting = PageWaiting(copy)
        let one = try JSONDecoder().decode(JSONValue.self, from: Data(Self.source("More", thread: nil).utf8))
        for _ in 0..<PageWaiting.most { #expect(try waiting.add(one)) }
        #expect(try !waiting.add(one) && waiting.comments().count == PageWaiting.most)
    }

    /// The editor opens a folder as what it was the first time, and a canvas's boards run as part of it.
    @Test func aCanvasThatBecomesAPageIsCopiedAnew() throws {
        let root = tmp(), data = tmp(), folder = try Self.canvas(root)
        let canvas = PageEditorCopy(source: folder, root: root.path, data: data)
        _ = try PageEditorTests.page(root, "<p>two</p>", type: "page")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("canvas.json"))
        let page = PageEditorCopy(source: folder, root: root.path, data: data)
        #expect(canvas.isCanvas && !page.isCanvas)
        #expect(canvas.id != page.id && canvas.page != page.page)
    }
}
