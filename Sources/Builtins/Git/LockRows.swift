import Core

/// What a diff's lock files changed, read beside the diff, and how each is shown.
struct LockDiffs: Equatable, Sendable {
    struct Read: Equatable, Sendable {
        /// Tells the versions it was read from, so the same diff isn't read again.
        let key: String
        /// Empty when the file can't be read as a lock file, or no package changed: its lines are shown then.
        let changes: [PackageChange]
    }
    var read: [String: Read] = [:]
    /// The files whose lines are shown after all, and those whose every package is.
    var lines: Set<String> = [], whole: Set<String> = []

    /// The packages of `path` to show, or nil for a file that shows its lines only.
    func changes(_ path: String) -> [PackageChange]? {
        guard let changes = read[path]?.changes, !changes.isEmpty else { return nil }
        return changes
    }
}

/// A row of a lock file's packages, in place of its lines.
enum LockRow: Equatable, Sendable {
    case bar(lines: Bool)   // the counts, Show Lines or Show Packages, and Stage
    case group(chosen: Bool)
    case package(PackageChange)
    case more(Int)

    /// How many packages are shown before "Show More".
    static let first = 12

    /// The bar, then the packages: those with other contents under the same version, those the project asks for, and
    /// those that came with them. `changes` is in that order. A lock file that doesn't say which is which has no
    /// groups.
    static func build(_ changes: [PackageChange], whole: Bool) -> [LockRow] {
        // One more row holds the last package as well as it holds the button.
        let shown = whole || changes.count <= first + 1 ? changes[...] : changes.prefix(first)
        var rows: [LockRow] = [.bar(lines: false)], group: Bool?
        for change in shown {
            if !change.rehashed, let chosen = change.chosen, chosen != group {
                rows.append(.group(chosen: chosen))
                group = chosen
            }
            rows.append(.package(change))
        }
        if shown.count < changes.count { rows.append(.more(changes.count - shown.count)) }
        return rows
    }
}
