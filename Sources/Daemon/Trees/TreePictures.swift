import Core
import Foundation

// The pictures the user shows with their words, on their way through a goal: to the manager, and to the tasks' agents.
// kelpd gives an agent those that a text begins with (`SentPictures`), so whoever is told something is shown them too.

/// The pictures the user sent Agents Overview's agent in its chat, for the goal it makes of their wish. They may answer
/// a question of its before it begins one, so pictures no goal has yet wait for up to an hour. A goal that has them
/// shares them with another of the same message.
/// Limit: a pause of that chat between the wish and the goal loses them. A picture that led to no goal goes to the next
/// one begun within the hour, in whichever project, since only the manager knows what it was about.
struct ShownPictures: Codable {
    static let most: TimeInterval = 3600
    private var files: [String] = [], at = Date.distantPast, isTaken = false

    mutating func sent(_ text: String, now: Date = Date()) {
        if isTaken || now > at + Self.most { (files, isTaken) = ([], false) }
        let new = SentPictures(text).files
        if !new.isEmpty { (files, at) = (files + new, now) }
    }
    mutating func take(now: Date = Date()) -> [String] {
        isTaken = true
        return now > at + Self.most ? [] : files
    }
}

extension Trees {
    /// Those of a photo and a scan too, which an agent gets a copy of that it can read.
    private static let shown = pictures.union(["heif", "avif", "tif", "tiff", "bmp"])

    /// Changes a goal with copies of the pictures at `paths`, which go again when the change is refused.
    func keeping(
        _ paths: [String]?, in id: String, _ edit: (inout TaskTree, _ kept: [String]?) throws -> Void
    ) throws -> (tree: TaskTree, kept: [String]?) {
        guard let paths, !paths.isEmpty else { return (try change(id) { try edit(&$0, nil) }, nil) }
        guard let tree = try store.tree(id) else {
            throw RPCError.invalidParams("There is no task tree \(id.prefix(8)).")
        }
        let keep = try keeper(of: tree)
        var kept: [String] = []
        do {
            for path in paths { kept.append(try keep(path, "picture-\(kept.count + 1)", Self.shown)) }
            return (try change(id) { try edit(&$0, kept) }, kept)
        } catch {
            forget(kept)
            throw error
        }
    }

    /// Takes away what `keeping` just copied.
    func forget(_ kept: [String]?) {
        guard let first = kept?.first else { return }
        Log.store.attempt("taking pictures away again") {
            try FileManager.default.removeItem(at: URL(fileURLWithPath: first).deletingLastPathComponent())
        }
    }

    /// Gives a goal just begun the pictures the user showed with their wish. One that can't be kept is left out: the
    /// goal is there, and its agent can do nothing about it.
    func keepShown(in tree: TaskTree) throws -> TaskTree {
        let new = hands.shown().filter { !$0.hasPrefix(hands.drafts.path) }   // those are another goal's already
        let fit = new.filter { Self.shown.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
        return Log.store.attempt("keeping what the user showed for \(tree.id)") {
            try keeping(fit, in: tree.id) { $0.files = $1 }.tree
        } ?? tree
    }

    /// `text` as an agent is shown `pictures` with it.
    static func first(_ pictures: [String]?, _ text: String) -> String {
        ((pictures ?? []).map(ShellQuote.escapedPath) + [text]).joined(separator: " ")
    }

    /// The same for a task's agent, which is told whose they are.
    /// Limit: one on a server is only told that there are some, as with a draft's files: they are on this Mac.
    static func showing(_ pictures: [String], _ text: String, onHost: Bool) -> String {
        guard !pictures.isEmpty else { return text }
        let isOne = pictures.count == 1, some = isOne ? "a picture" : "\(pictures.count) pictures"
        guard !onHost else {
            return text
                + "\n\nThe user also showed \(some), which can't be opened on this server. Go by the words, and "
                + "say so at the end if something was missing."
        }
        return first(pictures, text) + "\n\nThe \(isOne ? "picture" : "pictures") this begins with came from the user."
    }

    /// What the user said, for an agent to read: they may have sent pictures alone.
    static func said(_ words: String, _ files: [String]?) -> String {
        words.allSatisfy(\.isWhitespace) && files?.isEmpty == false ? "(They sent only the picture.)" : words
    }
}

extension TreeTalk { var said: String { Trees.said(words, files) } }
extension TreeQuestion { var said: String? { answer.map { Trees.said($0, files) } } }

extension TaskTree {
    /// The pictures the user showed that `task` is about, each once.
    func pictures(for task: TreeTask) -> [String] {
        let answers = questions.filter { $0.holds.isEmpty || $0.holds.contains(task.id) }.flatMap { $0.files ?? [] }
        let all = (files ?? []) + answers + (task.talk ?? []).flatMap { $0.files ?? [] }
        return all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
