import Core
import Foundation

/// A file or folder in a server's tree. It stays the same object from one listing to the next, so the outline keeps its
/// open folders, its selection and its scroll.
final class HostNode {
    let path: String
    fileprivate(set) var entry: HostListing.Entry
    /// What is in the folder; nil until it is read.
    fileprivate(set) var children: [HostNode]?
    /// What the name filter leaves of `children`, while it is on.
    fileprivate var narrowed: [HostNode]?

    init(_ path: String, _ entry: HostListing.Entry) { (self.path, self.entry) = (path, entry) }

    var isFolder: Bool { entry.kind == .folder }
}

/// A server's folders as far as they have been read, from "/" down.
struct HostTree {
    private let root = HostNode("/", .init(name: "/", kind: .folder))
    private var nodes: [String: HostNode] = [:]
    /// What the names are narrowed by; empty shows everything read.
    private(set) var filter = ""

    /// The rows under `node`, or at the top.
    func rows(_ node: HostNode?) -> [HostNode] {
        let node = node ?? root
        return (filter.isEmpty ? node.children : node.narrowed) ?? []
    }
    func node(_ path: String) -> HostNode? { path == "/" ? root : nodes[path] }
    var isEmpty: Bool { root.children == nil }

    /// The folders over `path`, the outermost first, without "/".
    static func above(_ path: String) -> [String] {
        var folders: [String] = [], folder = (path as NSString).deletingLastPathComponent
        while folder.count > 1 {
            folders.insert(folder, at: 0)
            folder = (folder as NSString).deletingLastPathComponent
        }
        return folders
    }
    static func child(_ name: String, of folder: String) -> String { folder == "/" ? "/" + name : folder + "/" + name }

    /// Takes a listing in: the outermost folder first, so each folder is in the tree before what is in it.
    mutating func take(_ listing: HostListing) {
        for folder in listing.folders.reversed() {
            guard let node = node(folder.path) else { continue }
            let was = Dictionary((node.children ?? []).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            node.entry.readable = folder.entries != nil
            node.children = (folder.entries ?? []).map { entry in
                let path = Self.child(entry.name, of: folder.path)
                // A folder that became a file is another row.
                guard let kept = was[path], kept.entry.kind == entry.kind else { return HostNode(path, entry) }
                kept.entry = entry
                return kept
            }
            for gone in was.keys { nodes[gone] = nil }
            for child in node.children ?? [] { nodes[child.path] = child }
        }
        if !filter.isEmpty { narrow(to: filter) }
    }

    /// Narrows the rows to the names that contain `text`, whatever their case, with the folders that lead to them.
    /// Only what has been read is looked through.
    mutating func narrow(to text: String) {
        filter = text
        guard !text.isEmpty else { return }
        _ = Self.keep(root, text)
    }
    private static func keep(_ node: HostNode, _ text: String) -> Bool {
        node.narrowed = (node.children ?? []).filter { keep($0, text) }
        return node.narrowed?.isEmpty == false || node.entry.name.localizedCaseInsensitiveContains(text)
    }
}
