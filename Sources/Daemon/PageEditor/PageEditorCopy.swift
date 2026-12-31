import Core
import CryptoKit
import Foundation

/// The copy of one page from claude.ai that the editor works on, in Kelp's home. It is made from the copy Kelp keeps in
/// the artifact's folder (`source`), which follows what agents publish. A canvas can be changed by hand: `base` is how
/// its files were given to the editor, so what differs from it is the user's, and a newer version waits for that to be
/// sent or put aside.
struct PageEditorCopy {
    let source: URL, work: URL, root: String
    /// Whether the page is a canvas of boards. The two canvases sent as one plain page open as that page.
    let isCanvas: Bool

    /// `source` is an artifact's folder, and `data` holds every page's copy. The editor opens a folder as what it was
    /// the first time, so an artifact that turns from a canvas into a page, or back, gets another one.
    init(source: URL, root: String, data: URL) {
        self.source = source
        self.root = root
        isCanvas = Artifacts.fileStat(source.appendingPathComponent("canvas.json").path) != nil
        let kind = isCanvas ? "canvas" : "page"
        let name = SHA256.hash(data: Data("\(kind) \(source.path)".utf8)).prefix(12).map { String(format: "%02x", $0) }
            .joined()
        work = data.appendingPathComponent("pages").appendingPathComponent(name)
    }

    var id: String { work.lastPathComponent }
    /// Whether changes put aside for a newer version still wait to be sent.
    var hasAside: Bool { Artifacts.fileStat(aside.path) != nil }
    /// The folder the editor opens, and in it the page's files. The editor keeps its own (comments, history) beside.
    var page: URL { work.appendingPathComponent("page") }
    private var files: URL { isCanvas ? page.appendingPathComponent("project") : page }
    private var base: URL { work.appendingPathComponent("base") }
    /// The sums of the files the editor was given last, by their path, and the changes put aside for a newer version.
    private var given: URL { work.appendingPathComponent("given.json") }
    private var aside: URL { work.appendingPathComponent("aside.json") }

    /// Makes the copy, or brings it to the page's latest version when the user has nothing unsent in it. Returns
    /// whether a newer version waits.
    func prepare() throws -> Bool {
        let now = try latest(), sums = now.mapValues { SHA256.hash(data: $0).description }
        let before = read([String: String].self, given)
        guard before != sums else { return false }
        if before != nil, isCanvas, try !PageChanges.between(base, files).isEmpty { return true }
        try put(now, sums, before: before)
        return false
    }

    /// What the user changed and hasn't sent, the changes put aside first.
    func changes() throws -> [PageChange] {
        guard isCanvas, FileManager.default.fileExists(atPath: base.path) else { return [] }
        return (read([PageChange].self, aside) ?? []) + (try PageChanges.between(base, files))
    }

    /// The changes went to an agent: from here on only what is changed after them counts.
    func sent() throws {
        FileManager.default.removeIfAny(aside)
        guard isCanvas else { return }
        FileManager.default.removeIfAny(base)
        try FileManager.default.copyItem(at: files, to: base)
    }

    /// Puts the user's changes aside, with the files as they left them, and gives the editor the newer version.
    func showNewer() throws {
        guard isCanvas else { return }
        let mine = work.appendingPathComponent("mine-\(UUID().uuidString.prefix(8))")
        try FileManager.default.copyItem(at: files, to: mine)
        let changes = (read([PageChange].self, aside) ?? []) + (try PageChanges.between(base, mine))
        try JSONEncoder().encode(changes).write(to: aside, options: .atomic)
        let now = try latest()
        try put(now, now.mapValues { SHA256.hash(data: $0).description }, before: nil)
    }

    private func read<T: Decodable>(_ type: T.Type, _ file: URL) -> T? {
        Artifacts.small(file.path).flatMap { data in
            Log.rpc.attempt("reading \(file.lastPathComponent)") { try JSONDecoder().decode(type, from: data) }
        }
    }

    /// The page's files as Kelp's copy has them now, by where the editor looks for them: the uploads they use are
    /// beside them, and linked from there.
    private func latest() throws -> [String: Data] {
        guard let main = Artifacts.small(source.appendingPathComponent(Artifacts.pageCopy).path, limit: 16 << 20) else {
            throw RPCError.invalidParams("no copy of this page on this Mac")
        }
        var all = [isCanvas ? "Main.dc.html" : "index.html": main]
        for path in PageChanges.files(in: source) where Artifacts.kept(path, in: source) != nil {
            all[path] = Artifacts.small(source.appendingPathComponent(path).path, limit: 16 << 20)
        }
        let blobs = Artifacts.blobs(root: root)
        for (path, data) in all where path.hasSuffix(".html") {
            let text = String(decoding: data, as: UTF8.self),
                up = path.split(separator: "/").dropLast().map { _ in "../" }
            all[path] = Data(Artifacts.linkedNearby(text, up: up.joined()).utf8)
            for id in Artifacts.uses(of: text).blobs {
                all["_blob/" + id] = Artifacts.small(blobs.appendingPathComponent(id).path, limit: 16 << 20)
            }
        }
        return all
    }

    private func put(_ now: [String: Data], _ sums: [String: String], before: [String: String]?) throws {
        let disk = FileManager.default
        if isCanvas {
            disk.removeIfAny(files)
        } else {   // the editor's own files are beside the page's
            for path in before?.keys ?? [:].keys { disk.removeIfAny(files.appendingPathComponent(path)) }
        }
        for (path, data) in now {
            let to = files.appendingPathComponent(path)
            try disk.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: to, options: .atomic)
        }
        if isCanvas {
            disk.removeIfAny(base)
            try disk.copyItem(at: files, to: base)
        }
        // Last, so a copy cut short is made again.
        try JSONEncoder().encode(sums).write(to: given, options: .atomic)
        guard !hasAside else { return }
        for name in try disk.contentsOfDirectory(atPath: work.path) where name.hasPrefix("mine-") {
            disk.removeIfAny(work.appendingPathComponent(name))
        }
    }
}
