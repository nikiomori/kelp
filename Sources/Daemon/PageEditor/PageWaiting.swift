import Core
import Foundation

/// The comments on a canvas until the user sends them. A canvas's boards are programs, which the editor runs as part of
/// itself: what it says the user wrote may be a board's. So a comment waits here, where no board can write, until the
/// user has read it in Kelp and sends it. An ordinary page's code is kept apart from the editor, and its comments go at
/// once.
struct PageWaiting {
    private struct Entry: Codable {
        var comment: PageComment
        /// The number of its thread on the canvas, and the message it is there.
        var thread: Int?, message: String?
        /// Sent, and not answered yet.
        var isSent = false
    }
    /// How many can wait. More are left on the canvas.
    static let most = 100
    private let copy: PageEditorCopy, file: URL, pictures: URL

    init(_ copy: PageEditorCopy) {
        self.copy = copy
        file = copy.work.appendingPathComponent("waiting.json")
        pictures = copy.work.appendingPathComponent("pictures")
    }

    private func entries() -> [Entry] {
        Artifacts.small(file.path).flatMap { data in
            Log.rpc.attempt("reading the comments that wait") { try JSONDecoder().decode([Entry].self, from: data) }
        } ?? []
    }
    private func keep(_ all: [Entry]) throws { try JSONEncoder().encode(all).write(to: file, options: .atomic) }

    /// Takes the comments in `source` (the editor's `WakeSource`). False when there is none, or no room for more.
    func add(_ source: JSONValue?) throws -> Bool {
        let threads = copy.threads() ?? [:], come = PageNews.comments(in: source, threads: threads)
        var all = entries()
        guard !come.isEmpty, all.count(where: { !$0.isSent }) + come.count <= Self.most else { return false }
        if all.isEmpty { FileManager.default.removeIfAny(pictures) }
        for (comment, thread) in come {
            let message = thread.flatMap { threads[$0]?.newestOfTheirs?["id"]?.string }
            var entry = Entry(comment: comment, thread: thread, message: message)
            entry.comment.picture = try kept(comment)
            // The same words sent again, or changed and sent again.
            all.removeAll { !$0.isSent && $0.message != nil && $0.message == entry.message }
            all.append(entry)
        }
        try keep(all)
        return true
    }

    /// The comment's picture, drawn anew into a file no board can change: what the user sees is all there is in it. nil
    /// for a file that isn't the editor's, or isn't a picture.
    private func kept(_ comment: PageComment) throws -> String? {
        guard let path = comment.picture, Paths.inside(path, copy.page.path),
            Artifacts.small(path, limit: 16 << 20) != nil, let drawn = PictureCopy.make(of: path)
        else { return nil }
        let copy = URL(fileURLWithPath: drawn)
        let file = pictures.appendingPathComponent(comment.id + "." + copy.pathExtension)
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: copy, to: file)
        return file.path
    }

    /// What the user hasn't sent, as it stands on the canvas now: one that was changed there has its new words, and one
    /// that was deleted or resolved is gone.
    func comments() -> [PageComment] {
        let threads = copy.threads()
        return entries().filter { !$0.isSent }.compactMap { entry in
            guard let threads, let message = entry.message else { return entry.comment }
            guard let thread = entry.thread.flatMap({ threads[$0] }), thread["status"]?.string != "resolved",
                let now = thread["messages"]?.array?.first(where: { $0["id"]?.string == message })?["text"]?.string
            else { return nil }
            var comment = entry.comment
            comment.words = now.visible
            return comment
        }
    }

    /// The comments with these ids were sent, or aren't to be. Those on the canvas still wait for an answer there.
    func sent(_ ids: Set<String>) throws {
        let all = entries().compactMap { entry -> Entry? in
            guard ids.contains(entry.comment.id) else { return entry }
            var sent = entry
            sent.isSent = true
            return entry.comment.isOnPage ? sent : nil
        }
        try keep(all)
    }

    /// The numbers of the threads that were sent and have no answer.
    func unanswered() -> Set<Int> { Set(entries().filter(\.isSent).compactMap(\.thread)) }
    func answered(_ threads: Set<Int>) throws {
        try keep(entries().filter { !$0.isSent || $0.thread.map(threads.contains) == false })
    }
}
