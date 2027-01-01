import Core
import CoreDatabases

/// The Databases panel's rows in order, built from what the daemon listed and what the user folded or typed. First
/// come an agent's questions, then the project with its databases (a branch's copy sits under the database it copies),
/// then what agents ran, then All My Databases by group. The find field matches a database's name, address,
/// environment or group.
@MainActor
struct DatabasePanelList {
    var databases: [DatabaseInfo] = [], library: [DatabaseInfo] = [], runs: [DatabaseRun] = []
    /// What the find field holds, trimmed and lowercased.
    var find = ""
    var libraryOpen = false, activityOpen = true
    /// Shows the activity of one agent's session only; nil shows everyone's.
    var only: String?
    var folded: Set<String> = []
    var health: [String: DatabaseHealth] = [:], libraryHealth: [String: DatabaseHealth] = [:]
    /// How many migrations each of the project's databases hasn't applied (`DatabasesEvent.migrations`).
    var migrations: [String: Int] = [:]
    /// The chats whose changes go through without asking, by the database they worked with last.
    var allowed: [String: [String]] = [:]

    var rows: [DatabasesPanel.Row] {
        var list: [DatabasesPanel.Row] = []
        let asking = runs.filter { $0.state == .asks }
        if !asking.isEmpty { list += [.heading(.asks)] + asking.map(DatabasesPanel.Row.asks) }
        // The project's row shows even when it uses none, because with All My Databases alone under it, those
        // databases would read as this project's.
        if !databases.isEmpty || !library.isEmpty {
            list.append(.project(count: databases.count))
            let under = databases.filter { copy in DatabasesPanel.nested(copy, among: databases) }
            for db in databases where !under.contains(db) {
                list += rows(of: db, library: false)
                for copy in under where copy.copy?.of == db.name { list += rows(of: copy, library: false) }
            }
            if !library.isEmpty { list.append(.use(empty: databases.isEmpty)) }
        }
        // The user's own reads (browsing tables in a tab) aren't news here; what agents ran, and any change, are.
        let ran = runs.filter { $0.state != .asks && ($0.session != nil || $0.changed != nil) }
            .filter { only == nil || $0.session == only }.prefix(30)
        if !ran.isEmpty, find.isEmpty {
            list.append(.heading(.activity(ran.count)))
            if activityOpen { list += ran.map(DatabasesPanel.Row.run) }
        }
        // Last, because agents don't see them.
        if !library.isEmpty {
            list.append(.heading(.library(library.count)))
            if libraryOpen || !find.isEmpty { list += libraryRows() }
        }
        return list
    }

    /// The groups by name, each with its databases, then the databases in no group. While finding, a group shows all
    /// its databases, because a group's name finds them too.
    private func libraryRows() -> [DatabasesPanel.Row] {
        let (groups, loose) = DatabasesPanel.grouped(library)
        var out: [DatabasesPanel.Row] = []
        for (name, members) in groups {
            let shown = members.flatMap { rows(of: $0, library: true) }
            if shown.isEmpty { continue }
            out.append(.group(name, count: members.count))
            if !folded.contains(name) || !find.isEmpty { out += shown }
        }
        return out + loose.flatMap { rows(of: $0, library: true) }
    }

    /// A database's row, with a row under it for what is wrong with the database, and one for the migrations it
    /// hasn't applied.
    private func rows(of db: DatabaseInfo, library: Bool) -> [DatabasesPanel.Row] {
        let words = [db.name, db.address, DatabaseLook.title(db.stage), db.group ?? ""].joined(separator: " ")
        if !find.isEmpty, !words.lowercased().contains(find) { return [] }
        var out: [DatabasesPanel.Row] = [.database(db, library: library)]
        if let checked = library ? libraryHealth[db.name] : health[db.name], checked.state != .ok,
            checked.state != .unknown
        {
            out.append(.problem(db, checked))
        }
        if !library { out += (allowed[db.name] ?? []).map { .allowsAll(db, session: $0) } }
        if !library, let left = migrations[db.name], left > 0 { out.append(.migrations(db, notApplied: left)) }
        return out
    }
}

extension DatabasesPanel.Row {
    /// What the row is about, kept across reads, so a row that came or went is told apart from one that moved.
    var key: String {
        switch self {
        case .heading(.asks): "heading asks"
        case .heading(.library): "heading library"
        case .heading(.activity): "heading activity"
        case .asks(let run): "asks \(run.id)"
        case .database(let db, let library): "database \(library) \(db.name)"
        case .group(let name, _): "group \(name)"
        case .problem(let db, _): "problem \(db.name)"
        case .migrations(let db, _): "migrations \(db.name)"
        case .allowsAll(let db, let session): "allows \(db.name) \(session)"
        case .project: "project"
        case .use: "use"
        case .run(let run): "run \(run.id)"
        }
    }
}
