import Core
import Foundation

/// What was changed by hand on a canvas, as an agent is told: a board's numbers in canvas.json by name, a text by the
/// lines it is in, a new file by where it is.
enum PageChanges {
    /// The files in `folder` by their path in it, hidden ones left out.
    static func files(in folder: URL) -> [String] {
        let all = FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []
        return all.filter { path in
            var isFolder: ObjCBool = false
            return !path.split(separator: "/").contains { $0.hasPrefix(".") }
                && FileManager.default.fileExists(
                    atPath: folder.appendingPathComponent(path).path, isDirectory: &isFolder)
                && !isFolder.boolValue
        }.sorted()
    }

    /// The changes from the files in `old` to those in `new`, both a canvas's.
    static func between(_ old: URL, _ new: URL) throws -> [PageChange] {
        try Set(files(in: old) + files(in: new)).sorted().flatMap { path -> [PageChange] in
            let from = old.appendingPathComponent(path), to = new.appendingPathComponent(path)
            func told(_ words: String, _ part: String = "") -> PageChange {
                .init(file: "project/" + path.visible.plainLine, part: part.visible.plainLine, words: words.visible)
            }
            guard Artifacts.fileStat(to.path) != nil else { return [told("removed")] }
            guard Artifacts.fileStat(from.path) != nil else { return [told("a new file, \(to.path)")] }
            let (before, after) = (try Data(contentsOf: from), try Data(contentsOf: to))
            guard before != after else { return [] }
            if path.hasSuffix(".json"), let was = json(before), let now = json(after) {
                return values(was, now).map { told($0.words, $0.part) }
            }
            guard let was = String(data: before, encoding: .utf8), let now = String(data: after, encoding: .utf8)
            else { return [told("replaced by \(to.path)")] }
            return lines(was, now).map { told($0.words, $0.part) }
        }
    }

    private static func json(_ data: Data) -> JSONValue? {
        Log.rpc.attempt("reading a canvas as JSON") { try JSONDecoder().decode(JSONValue.self, from: data) }
    }

    /// The values that differ, together for each thing they belong to: what a canvas lists (a board, a group) is two
    /// names deep. The editor lays the file out anew when it saves, so its text says nothing.
    static func values(_ old: JSONValue, _ new: JSONValue) -> [(part: String, words: String)] {
        var found: [(owner: String, change: String)] = []
        func look(_ old: JSONValue?, _ new: JSONValue?, _ path: [String]) {
            guard old != new else { return }
            if case .object(let was) = old, case .object(let now) = new {
                for key in Set(was.keys).union(now.keys).sorted() { look(was[key], now[key], path + [key]) }
                return
            }
            let name = path.dropFirst(2).joined(separator: ".")
            let change = "\(old.map(text) ?? "nothing") → \(new.map(text) ?? "nothing")"
            found.append((path.prefix(2).joined(separator: " "), name.isEmpty ? change : "\(name) \(change)"))
        }
        look(old, new, [])
        var order: [String] = [], byOwner: [String: [String]] = [:]
        for (owner, change) in found {
            if byOwner[owner] == nil { order.append(owner) }
            byOwner[owner, default: []].append(change)
        }
        return order.map { ($0, (byOwner[$0] ?? []).joined(separator: ", ")) }
    }

    private static func text(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = Log.rpc.attempt("telling a canvas's value") { try encoder.encode(value) }
        return json.map { String(decoding: $0, as: UTF8.self) } ?? "?"
    }

    /// The lines that differ, neighbours together, as they were and as they are.
    static func lines(_ old: String, _ new: String) -> [(part: String, words: String)] {
        let was = old.components(separatedBy: "\n"), now = new.components(separatedBy: "\n")
        var gone: Set<Int> = [], come: Set<Int> = []
        for change in now.difference(from: was) {
            switch change {
            case .remove(let at, _, _): gone.insert(at)
            case .insert(let at, _, _): come.insert(at)
            }
        }
        var found: [(part: String, words: String)] = [], i = 0, j = 0
        while i < was.count || j < now.count {
            let start = i
            var before: [String] = [], after: [String] = []
            while gone.contains(i) || come.contains(j) {
                if gone.contains(i) {
                    before.append(was[i])
                    i += 1
                } else {
                    after.append(now[j])
                    j += 1
                }
            }
            if before.isEmpty, after.isEmpty {
                i += 1
                j += 1
                continue
            }
            let (a, b) = narrowed(before.joined(separator: "\n"), after.joined(separator: "\n"))
            found.append(("line \(start + 1)", "from:\n\(a)\nto:\n\(b)"))
        }
        // The page links its uploads from the site's root; the editor's copy has them beside it.
        return found.map { part, words in
            (part, words.replacing(/(["'(=\s])(?:\.\.\/)*_blob\//) { "\($0.output.1)/_blob/" })
        }
    }

    /// Of a long line only the part that differs, with a little around it to find it by.
    private static func narrowed(_ old: String, _ new: String) -> (String, String) {
        guard max(old.count, new.count) > 600 else { return (old, new) }
        let a = Array(old), b = Array(new), most = min(a.count, b.count), around = 120
        var head = 0, tail = 0
        while head < most, a[head] == b[head] { head += 1 }
        while tail < most - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        func cut(_ text: [Character]) -> String {
            let from = max(0, head - around), to = min(text.count, text.count - tail + around)
            return (from > 0 ? "…" : "") + String(text[from..<to]) + (to < text.count ? "…" : "")
        }
        return (cut(a), cut(b))
    }
}
