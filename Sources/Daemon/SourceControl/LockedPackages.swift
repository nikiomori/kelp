import Core
import Foundation
import GitKit

/// The packages a lock file names, each with its versions and their hashes.
struct LockedPackages: Equatable {
    /// A version's hashes, by their algorithm. A package may be locked in several versions at once.
    typealias Versions = [String: [String: String]]
    var packages: [String: Versions] = [:]
    /// The packages the project itself asks for, or nil when the file doesn't say.
    var chosen: Set<String>?

    init() {}

    /// Nil when `data` isn't such a file in a format known here.
    init?(_ data: Data, _ kind: LockFile) {
        guard let text = String(data: data, encoding: .utf8), !text.hasPrefix("<<<<<<< "), !text.contains("\n<<<<<<< ")
        else { return nil }
        switch kind {
        case .npm: self.init(npm: data)
        case .cargo: self.init(cargo: text)
        case .swift: self.init(swift: data)
        }
    }

    private mutating func add(_ name: String, _ version: String, _ hashes: [String: String]) {
        packages[name, default: [:]][version, default: [:]].merge(hashes) { first, _ in first }
    }

    /// Limit: npm 7 and later (`packages`); npm 6 wrote a tree that is read as unknown.
    private init?(npm data: Data) {
        guard let root = data.jsonObject,
            let entries = root["packages"] as? [String: [String: Any]]
        else { return nil }
        var asked: Set<String> = []
        let folder = "node_modules/"
        for (path, entry) in entries {
            guard let start = path.range(of: folder, options: .backwards)?.upperBound else {
                // The project itself, or a workspace of it.
                for key in ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies"] {
                    asked.formUnion((entry[key] as? [String: Any] ?? [:]).keys)
                }
                continue
            }
            guard entry["link"] as? Bool != true, let version = entry["version"] as? String else { continue }
            var hashes: [String: String] = [:]
            for hash in (entry["integrity"] as? String ?? "").split(separator: " ") {
                let parts = hash.split(separator: "-", maxSplits: 1).map(String.init)
                if parts.count == 2 { hashes[parts[0]] = parts[1] }
            }
            if hashes.isEmpty { hashes["git"] = Self.commit(entry["resolved"] as? String) }
            add(String(path[start...]), version, hashes)
        }
        chosen = asked
    }

    private init?(cargo text: String) {
        var entries: [Int: [String: Any]] = [:]
        for (key, value) in MiniTOML(text).pairs {
            let parts = key.split(separator: ".")
            guard parts.count == 3, parts[0] == "package", let index = Int(parts[1]) else { continue }
            entries[index, default: [:]][String(parts[2])] = value
        }
        guard !entries.isEmpty else { return nil }
        var asked: Set<String> = []
        for entry in entries.values {
            guard let name = entry["name"] as? String, let version = entry["version"] as? String else { return nil }
            guard let source = entry["source"] as? String else {
                // One of the project's own crates. It names a dependency as "name", or "name 1.2.3" among several.
                asked.formUnion((entry["dependencies"] as? [String] ?? []).map { String($0.prefix { $0 != " " }) })
                continue
            }
            var hashes: [String: String] = [:]
            hashes["checksum"] = entry["checksum"] as? String
            hashes["git"] = Self.commit(source)
            add(name, version, hashes)
        }
        chosen = asked
    }

    private init?(swift data: Data) {
        guard let root = data.jsonObject,
            // Version 1 of the format has the pins a level down, under names of their own.
            let pins = (root["pins"] ?? (root["object"] as? [String: Any])?["pins"]) as? [[String: Any]]
        else { return nil }
        for pin in pins {
            guard let name = (pin["identity"] ?? pin["package"]) as? String,
                let state = pin["state"] as? [String: Any], let revision = state["revision"] as? String
            else { return nil }
            let commit = String(revision.prefix(7))
            if let version = state["version"] as? String {
                add(name, version, ["git": revision])
            } else {
                add(name, (state["branch"] as? String).map { "\($0) \(commit)" } ?? commit, [:])
            }
        }
    }

    /// The commit a git address ends with ("git+https://…#1a2b3c").
    private static func commit(_ address: String?) -> String? {
        guard let address, address.hasPrefix("git"), let mark = address.lastIndex(of: "#") else { return nil }
        return String(address[address.index(after: mark)...])
    }

    // MARK: comparing

    /// What changed from `old` to here. The packages with new contents under the same version come first, then the ones
    /// the project asks for, each part by name.
    func changes(from old: LockedPackages) -> [PackageChange] {
        let asked = chosen == nil && old.chosen == nil ? nil : (chosen ?? []).union(old.chosen ?? [])
        let all = Set(packages.keys).union(old.packages.keys).sorted {
            $0.compare($1, options: [.caseInsensitive, .numeric]) == .orderedAscending
        }
        let found = all.flatMap { name in
            Self.changes(name, old.packages[name] ?? [:], packages[name] ?? [:], chosen: asked?.contains(name))
        }
        let rank = { (change: PackageChange) in change.rehashed ? 0 : change.chosen == true ? 1 : 2 }
        return (0...2).flatMap { part in found.filter { rank($0) == part } }
    }

    /// Pairs the versions that went with those that came, the oldest with the oldest.
    private static func changes(_ name: String, _ old: Versions, _ new: Versions, chosen: Bool?) -> [PackageChange] {
        let sorted = { (versions: [String]) in
            versions.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        }
        let went = sorted(old.keys.filter { new[$0] == nil }), came = sorted(new.keys.filter { old[$0] == nil })
        let rehashed = sorted(
            new.keys.filter { version in
                // Hashes of another kind say nothing of the contents.
                old[version]?.contains { kind, hash in new[version]?[kind].map { $0 != hash } ?? false } ?? false
            })
        return rehashed.map { PackageChange(name: name, old: $0, new: $0, chosen: chosen) }
            + (0..<max(went.count, came.count)).map { index in
                PackageChange(
                    name: name, old: went.indices.contains(index) ? went[index] : nil,
                    new: came.indices.contains(index) ? came[index] : nil, chosen: chosen)
            }
    }
}

extension GitPackages: Handled {
    func handle(_ diff: DiffFiles) throws -> Result {
        guard let kind = LockFile(path: file) else { throw RPCError.invalidParams("“\(file)” is no lock file.") }
        let (repo, name) = try diff.place(id, session, turn, file)
        func side(_ blob: String) throws -> LockedPackages? {
            try Git.blob(blob, cwd: repo, remotes: diff.files.remotes).flatMap { LockedPackages($0, kind) }
        }
        guard let before = try old.map(side) ?? LockedPackages() else { return .init() }
        let after: LockedPackages?
        if live == true {
            let path = try diff.files.fetch(repo + "/" + name)
            after = FileManager.default.contents(atPath: path).flatMap { LockedPackages($0, kind) }
        } else {
            after = try new.map(side) ?? LockedPackages()
        }
        return .init(changes: after?.changes(from: before))
    }
}

extension Data {
    /// The JSON object this is the text of, or nil when it isn't one.
    var jsonObject: [String: Any]? { (try? JSONSerialization.jsonObject(with: self)) as? [String: Any] }
}
