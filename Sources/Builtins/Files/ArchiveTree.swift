import Core

/// What is inside an archive, as its tab shows it: folders and files like the Files panel's, and what is known of each.
struct ArchiveTree: Sendable {
    let nodes: [FileNode]
    /// How many files it holds, and their size once unpacked.
    let files: Int, bytes: Int
    /// The entries by the path of their node, which has no "/" at its end.
    private let entries: [String: ArchiveEntry]

    /// Sorting a big archive takes a moment, so it is made off the main thread.
    init(_ list: [ArchiveEntry] = []) {
        nodes = FileNode.tree(list.map(\.path))
        files = list.filter { !$0.path.hasSuffix("/") }.count
        bytes = list.reduce(0) { sum, entry in   // an archive may lie about its sizes
            let next = sum.addingReportingOverflow(entry.bytes)
            return next.overflow ? .max : next.partialValue
        }
        entries = Dictionary(
            list.map { ($0.path.hasSuffix("/") ? String($0.path.dropLast()) : $0.path, $0) },
            uniquingKeysWith: { first, _ in first })
    }

    /// The file whose contents the row at `path` shows, and its size. nil for a folder, and for a link that leads to no
    /// file in the archive.
    func source(of path: String) -> (member: String, bytes: Int)? {
        guard let entry = entries[path], let member = entry.source else { return nil }
        return (member, entries[member]?.bytes ?? entry.bytes)
    }

    /// The size on the row at `path`: only a file has one, as a link takes no room of its own.
    func size(of path: String) -> Int? {
        guard let entry = entries[path], entry.source == path else { return nil }
        return entry.bytes
    }
}
